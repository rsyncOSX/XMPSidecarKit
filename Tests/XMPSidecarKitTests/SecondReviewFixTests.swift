import Foundation
import Testing
@testable import XMPSidecarKit

/// Regressions for the second 1.0.0 review.
@Suite("Second review fixes")
struct SecondReviewFixTests {
    private let folder: TemporaryFolder
    private let photos: URL
    private let stateURL: URL
    private let store: JSONFileExchangeStateStore
    private let engine: XMPExchangeEngine
    private static let when = Date(timeIntervalSince1970: 1_796_375_523)

    init() throws {
        folder = try TemporaryFolder()
        photos = folder.url.appending(path: "owls", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        stateURL = folder.url.appending(path: "state.json")
        store = JSONFileExchangeStateStore(fileURL: stateURL)
        engine = XMPExchangeEngine(naming: .replaceExtension, store: store, now: { Self.when })
    }

    private func record(_ digest: String) -> XMPExchangeRecord {
        XMPExchangeRecord(rating: XMPRating(3), sidecarDigest: digest)
    }

    private func writeSidecar(_ name: String, rating: Int) throws {
        let text = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="\(rating)"/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        try Data(text.utf8).write(to: photos.appending(path: name))
    }

    /// N2
    @Test func `the store sees a file changed outside it`() async throws {
        try await store.merge(["A.ARW": record("a")], folder: photos)
        // Another instance resets the file.
        try Data(#"{"version":1,"folders":{}}"#.utf8).write(to: stateURL)
        #expect(try await store.load(folder: photos).records.isEmpty)
        try await store.merge(["B.ARW": record("b")], folder: photos)
        #expect(try await store.load(folder: photos).records.keys.sorted() == ["B.ARW"])
    }

    /// N3
    @Test func `a corrupt state file is moved aside and planning goes on`() async throws {
        try Data("{oops".utf8).write(to: stateURL)
        let plan = try await engine.planExport(folder: photos, items: [
            XMPExchangeItem(fileName: "A.ARW", appRating: XMPRating(4)),
        ])
        #expect(plan.entries.map(\.action) == [.createSidecar])
        let moved = try #require(await store.quarantinedFileURL)
        #expect(moved.lastPathComponent.hasPrefix("state.json.corrupt-"))
        #expect(try Data(contentsOf: moved) == Data("{oops".utf8))
        #expect(await engine.apply(plan).stateError == nil)
        #expect(try await store.load(folder: photos).records.keys.sorted() == ["A.ARW"])
    }

    @Test func `a state file from a newer version is refused and left alone`() async throws {
        let newer = Data(#"{"version":2,"folders":{}}"#.utf8)
        try newer.write(to: stateURL)
        await #expect(throws: XMPExchangeError.self) {
            try await store.load(folder: photos)
        }
        #expect(try Data(contentsOf: stateURL) == newer)
        #expect(await store.quarantinedFileURL == nil)
    }

    /// N5
    @Test func `sidecar URLs refuse names outside the folder`() {
        #expect(SidecarNaming.replaceExtension.sidecarURL(for: "../x/IMG.ARW", in: photos) == nil)
        #expect(SidecarNaming.replaceExtension.sidecarURL(for: "IMG.ARW", in: photos)?.lastPathComponent == "IMG.xmp")
    }

    @Test func `a forged entry cannot name a file that is not a sidecar`() async throws {
        let original = photos.appending(path: "IMG_7.ARW")
        let bytes = Data("raw bytes".utf8)
        try bytes.write(to: original)
        let plan = XMPExchangePlan(folder: photos, direction: .export, naming: .replaceExtension, entries: [
            XMPPlanEntry(
                fileName: "IMG_7.ARW",
                sidecarName: "IMG_7.ARW",
                appRating: XMPRating(5),
                sidecarRating: nil,
                action: .updateSidecar,
                observedSidecarDigest: SidecarDigest.sha256(bytes),
            ),
        ])
        let results = await engine.apply(plan).results
        guard case .failed(.invalidSidecarName) = results.first?.outcome else {
            Issue.record("forged entry applied as \(String(describing: results.first?.outcome))")
            return
        }
        #expect(try Data(contentsOf: original) == bytes)
    }

    /// N6
    @Test func `a repeated file name is planned once`() async throws {
        let plan = try await engine.planExport(folder: photos, items: [
            XMPExchangeItem(fileName: "D.ARW", appRating: XMPRating(2)),
            XMPExchangeItem(fileName: "D.ARW", appRating: XMPRating(4)),
        ])
        #expect(plan.entries.map(\.fileName) == ["D.ARW"])
        #expect(plan.entries.first?.appRating == XMPRating(2))
        #expect(plan.entries.first?.action == .createSidecar)
        #expect(plan.entries.first?.notices == [.repeatedItemsIgnored(1)])
    }

    /// N7
    @Test func `import reads through a symbolic link and export refuses it`() async throws {
        let catalog = folder.url.appending(path: "catalog", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        let target = catalog.appending(path: "IMG_1.xmp")
        try writeSidecar("../catalog/IMG_1.xmp", rating: 4)
        try FileManager.default.createSymbolicLink(at: photos.appending(path: "IMG_1.xmp"), withDestinationURL: target)
        let items = [XMPExchangeItem(fileName: "IMG_1.ARW", appRating: nil)]

        let importPlan = try await engine.planImport(folder: photos, items: items)
        #expect(importPlan.entries.map(\.action) == [.importRating(XMPRating(4))])
        let imported = await engine.apply(importPlan).results
        #expect(imported.map(\.outcome) == [.importValue(XMPRating(4))])

        let exportPlan = try await engine.planExport(
            folder: photos,
            items: [XMPExchangeItem(fileName: "IMG_1.ARW", appRating: XMPRating(1))],
        )
        guard case .failed(.unreadableSidecar) = exportPlan.entries.first?.action else {
            Issue.record("export planned as \(String(describing: exportPlan.entries.first?.action))")
            return
        }
    }

    @Test func `the single sidecar lookup follows the format policy`() throws {
        try writeSidecar("_DSC1.xmp", rating: 3)
        #expect(SidecarLocator.existingSidecarName(for: "_DSC1.ARW", in: photos, naming: .replaceExtension) == "_DSC1.xmp")
        #expect(SidecarLocator.existingSidecarName(for: "_DSC1.JPG", in: photos, naming: .replaceExtension) == nil)
    }

    // MARK: - Third review

    /// A
    @Test func `a second corruption is moved aside too`() async throws {
        try Data("{oops".utf8).write(to: stateURL)
        _ = try await store.load(folder: photos)
        let first = try #require(await store.quarantinedFileURL)

        try Data("{again".utf8).write(to: stateURL)
        #expect(try await store.load(folder: photos).records.isEmpty)
        let second = try #require(await store.quarantinedFileURL)
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data("{oops".utf8))
        #expect(try Data(contentsOf: second) == Data("{again".utf8))
        try await store.merge(["A.ARW": record("a")], folder: photos)
        #expect(try await store.load(folder: photos).records.count == 1)
    }

    /// B
    @Test func `two stores on one file keep every record`() async throws {
        let one = store
        let two = JSONFileExchangeStateStore(fileURL: stateURL)
        let photos = photos
        try await withThrowingTaskGroup { group in
            for index in 0 ..< 200 {
                let target = index.isMultiple(of: 2) ? one : two
                group.addTask {
                    let record = XMPExchangeRecord(rating: XMPRating(3), sidecarDigest: "d\(index)")
                    try await target.merge(["IMG_\(index).ARW": record], folder: photos)
                }
            }
            try await group.waitForAll()
        }
        #expect(try await one.load(folder: photos).records.count == 200)
    }

    /// C
    @Test func `one bad record is dropped, not the whole file`() async throws {
        let key = JSONFileExchangeStateStore.key(for: photos)
        let text = """
        {"version":1,"folders":{"\(key)":{"records":{
          "A.ARW":{"rating":{"value":3},"sidecarDigest":"a"},
          "B.ARW":{"rating":{"value":99},"sidecarDigest":"b"}
        }}}}
        """
        try Data(text.utf8).write(to: stateURL)
        #expect(try await store.load(folder: photos).records.keys.sorted() == ["A.ARW"])
        #expect(await store.droppedRecordCount == 1)
        #expect(await store.quarantinedFileURL == nil)
    }

    /// D
    @Test func `a missing version reads as version 1`() async throws {
        let key = JSONFileExchangeStateStore.key(for: photos)
        let text = #"{"folders":{"\#(key)":{"records":{"A.ARW":{"rating":{"value":3},"sidecarDigest":"a"}}}}}"#
        try Data(text.utf8).write(to: stateURL)
        #expect(try await store.load(folder: photos).records.count == 1)
        #expect(await store.quarantinedFileURL == nil)
    }

    /// H
    @Test func `a forged entry without a sidecar name fails as invalid`() async {
        let plan = XMPExchangePlan(folder: photos, direction: .export, naming: .replaceExtension, entries: [
            XMPPlanEntry(
                fileName: "IMG_8.ARW",
                sidecarName: "",
                appRating: XMPRating(5),
                sidecarRating: nil,
                action: .createSidecar,
                observedSidecarDigest: nil,
            ),
        ])
        let results = await engine.apply(plan).results
        #expect(results.map(\.outcome) == [.failed(.invalidSidecarName(""))])
    }
}
