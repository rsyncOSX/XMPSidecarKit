import Foundation
import Testing
@testable import XMPSidecarKit

private func rating(_ value: Int?) -> XMPRating? {
    value.flatMap { XMPRating($0) }
}

private func record(_ value: Int?, digest: String = "old") -> XMPExchangeRecord {
    XMPExchangeRecord(rating: rating(value), sidecarDigest: digest)
}

/// The change-detection table in the design, as pure rules.
@Suite("Change detection rules")
struct ChangeDetectionRuleTests {
    private func action(
        app: Int?,
        sidecar: Int?,
        digest: String,
        record: XMPExchangeRecord?,
        _ direction: XMPExchangeDirection,
    ) -> XMPPlanEntry.Action {
        XMPExchangePlanner.action(
            appRating: rating(app),
            sidecarRating: rating(sidecar),
            sidecarDigest: digest,
            record: record,
            direction: direction,
        )
    }

    @Test func `nothing changed`() {
        #expect(action(app: 3, sidecar: 3, digest: "old", record: record(3), .export) == .unchanged)
        #expect(action(app: 3, sidecar: 3, digest: "old", record: record(3), .import) == .unchanged)
    }

    @Test func `changed in the app only`() {
        #expect(action(app: 4, sidecar: 3, digest: "old", record: record(3), .export) == .updateSidecar)
        #expect(action(app: 4, sidecar: 3, digest: "old", record: record(3), .import) == .skipped(.appNewer))
    }

    @Test func `changed in the sidecar only`() {
        #expect(action(app: 3, sidecar: 5, digest: "new", record: record(3), .export) == .skipped(.sidecarNewer))
        #expect(action(app: 3, sidecar: 5, digest: "new", record: record(3), .import) == .importRating(rating(5)))
    }

    @Test func `sidecar edited elsewhere, rating untouched`() {
        #expect(action(app: 3, sidecar: 3, digest: "new", record: record(3), .export) == .unchanged)
        #expect(action(app: 3, sidecar: 3, digest: "new", record: record(3), .import) == .unchanged)
    }

    @Test func `both changed to the same rating`() {
        #expect(action(app: 4, sidecar: 4, digest: "new", record: record(3), .export) == .unchanged)
        #expect(action(app: 4, sidecar: 4, digest: "new", record: record(3), .import) == .unchanged)
    }

    @Test func `both changed to different ratings`() {
        #expect(action(app: 4, sidecar: 2, digest: "new", record: record(3), .export) == .conflict)
        #expect(action(app: 4, sidecar: 2, digest: "new", record: record(3), .import) == .conflict)
    }

    @Test func `rating cleared in the editor is imported as unrated`() {
        // Lightroom writes 0 for "no stars"; 0 is the same as no rating.
        #expect(action(app: 3, sidecar: 0, digest: "new", record: record(3), .import) == .importRating(nil))
        #expect(action(app: 3, sidecar: nil, digest: "new", record: record(3), .import) == .importRating(nil))
    }

    @Test func `rating cleared in RawCull clears the sidecar on export`() {
        #expect(action(app: nil, sidecar: 3, digest: "old", record: record(3), .export) == .clearSidecarRating)
        #expect(action(app: nil, sidecar: 3, digest: "old", record: record(3), .import) == .skipped(.appNewer))
    }

    @Test func `first exchange, sidecar without rating`() {
        #expect(action(app: 3, sidecar: nil, digest: "d", record: nil, .export) == .updateSidecar)
        #expect(action(app: 3, sidecar: nil, digest: "d", record: nil, .import) == .skipped(.noSidecarRating))
    }

    @Test func `first exchange, ratings differ`() {
        #expect(action(app: 3, sidecar: 4, digest: "d", record: nil, .export) == .conflict)
        #expect(action(app: 3, sidecar: 4, digest: "d", record: nil, .import) == .conflict)
    }

    @Test func `first exchange, ratings agree`() {
        #expect(action(app: -1, sidecar: -1, digest: "d", record: nil, .export) == .unchanged)
    }

    @Test func `first exchange, rating only in the sidecar`() {
        // An existing Lightroom cull, continued in RawCull.
        #expect(action(app: nil, sidecar: 4, digest: "d", record: nil, .import) == .importRating(rating(4)))
        #expect(action(app: nil, sidecar: 4, digest: "d", record: nil, .export) == .skipped(.noAppDecision))
    }

    @Test func `first exchange, neither side rated`() {
        #expect(action(app: nil, sidecar: 0, digest: "d", record: nil, .export) == .skipped(.noAppDecision))
        #expect(action(app: nil, sidecar: 0, digest: "d", record: nil, .import) == .skipped(.noSidecarRating))
    }

    @Test func `missing sidecar`() {
        #expect(XMPExchangePlanner.missingSidecarAction(appRating: rating(3), direction: .export) == .createSidecar)
        #expect(XMPExchangePlanner.missingSidecarAction(appRating: nil, direction: .export) == .skipped(.noAppDecision))
        // A deleted sidecar never clears a rating in the app.
        #expect(XMPExchangePlanner.missingSidecarAction(appRating: rating(3), direction: .import)
            == .skipped(.noSidecarRating))
    }
}

/// Planning against real folders and the JSON state store.
@Suite("Planning")
struct PlanningTests {
    private let folder: TemporaryFolder
    private let photos: URL
    private let store: JSONFileExchangeStateStore
    private let engine: XMPExchangeEngine

    init() throws {
        folder = try TemporaryFolder()
        photos = folder.url.appending(path: "owls", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        store = JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json"))
        engine = XMPExchangeEngine(naming: .replaceExtension, store: store)
    }

    private func write(_ name: String, rating value: String?, extra: String = "") throws {
        let ratingAttribute = value.map { #" xmp:Rating="\#($0)""# } ?? ""
        let text = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"\(ratingAttribute)\(extra)/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        try Data(text.utf8).write(to: photos.appending(path: name))
    }

    private func digest(_ name: String) throws -> String {
        try SidecarDigest.sha256(Data(contentsOf: photos.appending(path: name)))
    }

    private func item(_ name: String, _ value: Int?) -> XMPExchangeItem {
        XMPExchangeItem(fileName: name, appRating: rating(value))
    }

    private func actions(_ plan: XMPExchangePlan) -> [String: XMPPlanEntry.Action] {
        Dictionary(uniqueKeysWithValues: plan.entries.map { ($0.fileName, $0.action) })
    }

    @Test func `first export of a fresh catalog`() async throws {
        try write("b.xmp", rating: nil)
        try write("c.xmp", rating: "3")
        try write("d.xmp", rating: "5")

        let plan = try await engine.planExport(folder: photos, items: [
            item("a.ARW", 3), item("b.ARW", 4), item("c.ARW", 3), item("d.ARW", 2), item("e.ARW", nil),
        ])
        #expect(plan.direction == .export)
        #expect(plan.entries.map(\.fileName) == ["a.ARW", "b.ARW", "c.ARW", "d.ARW", "e.ARW"])
        let actions = actions(plan)
        #expect(actions["a.ARW"] == .createSidecar)
        #expect(actions["b.ARW"] == .updateSidecar)
        #expect(actions["c.ARW"] == .unchanged)
        #expect(actions["d.ARW"] == .conflict)
        #expect(actions["e.ARW"] == .skipped(.noAppDecision))
        #expect(plan.conflicts.map(\.fileName) == ["d.ARW"])
    }

    @Test func `entries carry names, ratings and digests`() async throws {
        try write("c.xmp", rating: "3")
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3), item("c.ARW", 4)])
        let new = try #require(plan.entries.first)
        #expect(new.sidecarName == "a.xmp")
        #expect(new.observedSidecarDigest == nil)
        let existing = try #require(plan.entries.last)
        #expect(existing.sidecarName == "c.xmp")
        #expect(existing.appRating == rating(4))
        #expect(existing.sidecarRating == rating(3))
        #expect(try existing.observedSidecarDigest == digest("c.xmp"))
    }

    @Test func `import after editing in another editor`() async throws {
        try write("a.xmp", rating: "3")
        try write("b.xmp", rating: "3")
        try write("c.xmp", rating: "3")
        try await store.save(XMPFolderState(records: [
            "a.ARW": XMPExchangeRecord(rating: rating(3), sidecarDigest: digest("a.xmp")),
            "b.ARW": XMPExchangeRecord(rating: rating(3), sidecarDigest: digest("b.xmp")),
            "c.ARW": XMPExchangeRecord(rating: rating(3), sidecarDigest: digest("c.xmp")),
        ]), folder: photos)
        // The editor changes a and c; RawCull changes c and d.
        try write("a.xmp", rating: "5")
        try write("c.xmp", rating: "1")

        let plan = try await engine.planImport(folder: photos, items: [
            item("a.ARW", 3), item("b.ARW", 3), item("c.ARW", 4),
        ])
        let actions = actions(plan)
        #expect(actions["a.ARW"] == .importRating(rating(5)))
        #expect(actions["b.ARW"] == .unchanged)
        #expect(actions["c.ARW"] == .conflict)
    }

    @Test func `upper-case sidecar is planned under its name on disk`() async throws {
        try write("A.XMP", rating: "2")
        let plan = try await engine.planImport(folder: photos, items: [item("A.ARW", nil)])
        #expect(plan.entries.first?.sidecarName == "A.XMP")
        #expect(plan.entries.first?.action == .importRating(rating(2)))
    }

    @Test func `formats and pairs are skipped with a reason`() async throws {
        let plan = try await engine.planExport(folder: photos, items: [
            item("p.JPG", 3), item("p.ARW", 3), item("q.DNG", 4),
        ])
        let actions = actions(plan)
        #expect(actions["p.ARW"] == .createSidecar)
        #expect(actions["p.JPG"] == .skipped(.sidecarSharedWith("p.ARW")))
        #expect(actions["q.DNG"] == .skipped(.embeddedXMPFormat))
        #expect(plan.entries.first { $0.fileName == "q.DNG" }?.sidecarName == "")
    }

    @Test func `sidecars RawCull must not change are skipped both ways`() async throws {
        try write("a.xmp", rating: "2.5")
        // The rating twice, as an attribute and as an element: well-formed, but
        // which value counts is unclear.
        let duplicated = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="3">
           <xmp:Rating>4</xmp:Rating>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        try Data(duplicated.utf8).write(to: photos.appending(path: "b.xmp"))
        for direction in [XMPExchangeDirection.export, .import] {
            let items = [item("a.ARW", 3), item("b.ARW", 3)]
            let plan = try await direction == .export
                ? engine.planExport(folder: photos, items: items)
                : engine.planImport(folder: photos, items: items)
            let actions = actions(plan)
            #expect(actions["a.ARW"] == .skipped(.unsupportedRating("2.5")))
            #expect(actions["b.ARW"] == .skipped(.unsupportedXMPForm))
        }
    }

    @Test func `malformed and unreadable sidecars fail with a reason`() async throws {
        try Data("<x:xmpmeta".utf8).write(to: photos.appending(path: "a.xmp"))
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3)])
        guard case .failed(.malformedXMP) = plan.entries.first?.action else {
            Issue.record("expected malformedXMP, got \(String(describing: plan.entries.first?.action))")
            return
        }
    }

    @Test(arguments: [XMPExchangeDirection.export, .import])
    func `a truncated sidecar fails instead of reading as unrated`(direction: XMPExchangeDirection) async throws {
        // The case found in manual testing: exported at 5 stars, then the file
        // was cut off before its rating. Import must not offer "unrated".
        let url = try #require(Bundle.module.url(
            forResource: "Fixtures/dxo-photolab-truncated.xmp", withExtension: nil,
        ))
        try Data(contentsOf: url).write(to: photos.appending(path: "a.xmp"))
        try await store.save(XMPFolderState(records: ["a.ARW": record(5)]), folder: photos)
        let items = [item("a.ARW", 5)]
        let plan = try await direction == .export
            ? engine.planExport(folder: photos, items: items)
            : engine.planImport(folder: photos, items: items)
        guard case .failed(.malformedXMP) = plan.entries.first?.action else {
            Issue.record("expected malformedXMP, got \(String(describing: plan.entries.first?.action))")
            return
        }
    }

    @Test func `the Windows rating notice shows only when RawCull would write`() async throws {
        let windows = #" xmlns:MicrosoftPhoto="http://ns.microsoft.com/photo/1.0/" MicrosoftPhoto:Rating="50""#
        try write("a.xmp", rating: "3", extra: windows)
        try write("b.xmp", rating: "3", extra: windows)
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 4), item("b.ARW", 3)])
        let notices = Dictionary(uniqueKeysWithValues: plan.entries.map { ($0.fileName, $0.notices) })
        #expect(notices["a.ARW"] == [.microsoftPhotoRatingPresent("50")]) // conflict: may be written
        #expect(notices["b.ARW"] == []) // unchanged
    }

    @Test func `deleted sidecar is recreated on export and never clears on import`() async throws {
        try await store.save(XMPFolderState(records: ["a.ARW": record(3, digest: "gone")]), folder: photos)
        let export = try await engine.planExport(folder: photos, items: [item("a.ARW", 3)])
        let `import` = try await engine.planImport(folder: photos, items: [item("a.ARW", 3)])
        #expect(export.entries.first?.action == .createSidecar)
        #expect(`import`.entries.first?.action == .skipped(.noSidecarRating))
    }

    @Test func `planning writes nothing`() async throws {
        try write("c.xmp", rating: "3")
        let before = try digest("c.xmp")
        _ = try await engine.planExport(folder: photos, items: [item("a.ARW", 3), item("c.ARW", 5)])
        #expect(try digest("c.xmp") == before)
        #expect(!FileManager.default.fileExists(atPath: photos.appending(path: "a.xmp").path(percentEncoded: false)))
        #expect(try await store.load(folder: photos).records.isEmpty)
    }
}
