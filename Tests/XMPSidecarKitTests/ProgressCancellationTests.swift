import Foundation
import Testing
@testable import XMPSidecarKit

@Suite("Progress and cancellation")
struct ProgressCancellationTests {
    private let folder: TemporaryFolder
    private let photos: URL
    private let store: JSONFileExchangeStateStore
    private let engine: XMPExchangeEngine
    private let items: [XMPExchangeItem]

    init() throws {
        folder = try TemporaryFolder()
        photos = folder.url.appending(path: "owls", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        store = JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json"))
        engine = XMPExchangeEngine(naming: .replaceExtension, store: store)
        items = (1 ... 5).map { XMPExchangeItem(fileName: "IMG_\($0).ARW", appRating: XMPRating(3)) }
    }

    private func sidecarExists(_ index: Int) -> Bool {
        FileManager.default.fileExists(atPath: photos.appending(path: "IMG_\(index).xmp").path(percentEncoded: false))
    }

    /// Collects progress reports from the engine's actor.
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [XMPExchangeProgress] = []

        func append(_ progress: XMPExchangeProgress) {
            lock.withLock { stored.append(progress) }
        }

        var all: [XMPExchangeProgress] {
            lock.withLock { stored }
        }
    }

    /// Cancels the current task once `count` files are done.
    private static func cancel(after count: Int) -> XMPProgressHandler {
        { progress in
            if progress.completed == count {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
    }

    @Test func `plan and apply report every file in order`() async throws {
        let planning = Reports()
        let plan = try await engine.planExport(folder: photos, items: items, progress: planning.append)
        #expect(planning.all.map(\.completed) == [1, 2, 3, 4, 5])
        #expect(planning.all.allSatisfy { $0.phase == .planning && $0.total == 5 })
        #expect(planning.all.map(\.fileName) == items.map(\.fileName))
        #expect(planning.all.last?.fractionCompleted == 1)

        let applying = Reports()
        let outcome = await engine.apply(plan, progress: applying.append)
        #expect(!outcome.wasCancelled)
        #expect(applying.all.map(\.completed) == [1, 2, 3, 4, 5])
        #expect(applying.all.allSatisfy { $0.phase == .applying && $0.total == 5 })
    }

    @Test func `an empty plan is complete`() {
        #expect(XMPExchangeProgress(phase: .applying, completed: 0, total: 0, fileName: "").fractionCompleted == 1)
    }

    @Test func `a cancelled task plans nothing`() async {
        let engine = engine
        let photos = photos
        let items = items
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.planExport(folder: photos, items: items)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func `cancelling while planning throws`() async {
        let engine = engine
        let photos = photos
        let items = items
        let reports = Reports()
        let task = Task {
            try await engine.planImport(folder: photos, items: items) { progress in
                reports.append(progress)
                Self.cancel(after: 2)(progress)
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(reports.all.map(\.completed) == [1, 2])
    }

    @Test func `cancelling while applying stops between files and keeps what was done`() async throws {
        let plan = try await engine.planExport(folder: photos, items: items)
        let engine = engine
        let outcome = await Task {
            await engine.apply(plan, progress: Self.cancel(after: 2))
        }.value

        #expect(outcome.wasCancelled)
        #expect(outcome.stateError == nil)
        #expect(outcome.results.map(\.outcome) == [.written, .written, .cancelled, .cancelled, .cancelled])
        #expect((1 ... 5).map(sidecarExists) == [true, true, false, false, false])
        #expect(try await store.load(folder: photos).records.keys.sorted() == ["IMG_1.ARW", "IMG_2.ARW"])

        // Planning again carries on where the cancelled apply stopped.
        let again = try await engine.planExport(folder: photos, items: items)
        #expect(again.entries.map(\.action) == [
            .unchanged, .unchanged, .createSidecar, .createSidecar, .createSidecar,
        ])
    }
}
