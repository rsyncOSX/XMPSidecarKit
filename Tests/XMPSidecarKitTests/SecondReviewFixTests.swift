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
        let moved = stateURL.appendingPathExtension("corrupt")
        #expect(await store.quarantinedFileURL == moved)
        #expect(try Data(contentsOf: moved) == Data("{oops".utf8))
        #expect(try await engine.apply(plan).stateError == nil)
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
        let results = try await engine.apply(plan).results
        guard case .failed(.writeFailed) = results.first?.outcome else {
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
        let imported = try await engine.apply(importPlan).results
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
}
