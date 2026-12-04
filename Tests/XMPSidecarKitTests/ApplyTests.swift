import Foundation
import Testing
@testable import XMPSidecarKit

@Suite("Applying plans")
struct ApplyTests {
    private let folder: TemporaryFolder
    private let photos: URL
    private let store: JSONFileExchangeStateStore
    private let engine: XMPExchangeEngine
    private static let when = Date(timeIntervalSince1970: 1_796_375_523)
    private static let whenText = "2026-12-04T10:12:03+01:00"

    init() throws {
        folder = try TemporaryFolder()
        photos = folder.url.appending(path: "owls", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        store = JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json"))
        engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: store,
            now: { Self.when },
            timeZone: TimeZone(identifier: "Europe/Oslo") ?? .current,
        )
    }

    // MARK: - Helpers

    private func rating(_ value: Int?) -> XMPRating? {
        value.flatMap { XMPRating($0) }
    }

    private func item(_ name: String, _ value: Int?) -> XMPExchangeItem {
        XMPExchangeItem(fileName: name, appRating: rating(value))
    }

    private func write(_ name: String, rating value: String?) throws {
        let attribute = value.map { #" xmp:Rating="\#($0)""# } ?? ""
        let text = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"\(attribute)
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.35"/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        try Data(text.utf8).write(to: photos.appending(path: name))
    }

    private func data(_ name: String) throws -> Data {
        try Data(contentsOf: photos.appending(path: name))
    }

    private func sidecarRating(_ name: String) throws -> XMPRating? {
        try XMPSidecarReader.read(data(name)).rating
    }

    private func outcomes(_ results: [XMPApplyResult]) -> [String: XMPApplyResult.Outcome] {
        Dictionary(uniqueKeysWithValues: results.map { ($0.fileName, $0.outcome) })
    }

    private func records() async throws -> [String: XMPExchangeRecord] {
        try await store.load(folder: photos).records
    }

    // MARK: - Export

    @Test func `export creates and updates sidecars and records them`() async throws {
        try write("b.xmp", rating: nil)
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3), item("b.ARW", -1)])
        let results = await engine.apply(plan).results

        #expect(results.map(\.fileName) == ["a.ARW", "b.ARW"])
        #expect(outcomes(results) == ["a.ARW": .written, "b.ARW": .written])
        #expect(try sidecarRating("a.xmp") == rating(3))
        #expect(try sidecarRating("b.xmp") == rating(-1))
        #expect(try XMPSidecarReader.read(data("b.xmp")).metadataDate == Self.whenText)
        // Other properties in b.xmp are kept.
        #expect(try String(bytes: data("b.xmp"), encoding: .utf8)?.contains(#"crs:Exposure2012="+0.35""#) == true)

        let saved = try await records()
        #expect(try saved["a.ARW"] == XMPExchangeRecord(rating: rating(3), sidecarDigest: SidecarDigest.sha256(data("a.xmp"))))
        #expect(try saved["b.ARW"]?.sidecarDigest == SidecarDigest.sha256(data("b.xmp")))
    }

    @Test func `after an export everything plans as unchanged`() async throws {
        try write("b.xmp", rating: "2")
        let items = [item("a.ARW", 3), item("b.ARW", 2)]
        _ = try await engine.apply(engine.planExport(folder: photos, items: items)).results

        let again = try await engine.planExport(folder: photos, items: items)
        #expect(again.entries.map(\.action) == [.unchanged, .unchanged])
        let `import` = try await engine.planImport(folder: photos, items: items)
        #expect(`import`.entries.map(\.action) == [.unchanged, .unchanged])
    }

    @Test func `a sidecar changed after planning is refused, not overwritten`() async throws {
        try write("b.xmp", rating: "2")
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3), item("b.ARW", 4)])
        // b.ARW has no record and differs → conflict; resolve it, then change the file.
        try write("b.xmp", rating: "5")
        try Data("someone else".utf8).write(to: photos.appending(path: "a.xmp"))
        let before = try data("b.xmp")

        let results = await engine.apply(plan, resolutions: ["b.ARW": .keepApp]).results
        #expect(outcomes(results) == ["a.ARW": .failed(.staleSidecar), "b.ARW": .failed(.staleSidecar)])
        #expect(try data("b.xmp") == before)
        #expect(try String(bytes: data("a.xmp"), encoding: .utf8) == "someone else")
        #expect(try await records().isEmpty)
    }

    @Test func `no temporary files are left behind`() async throws {
        try write("b.xmp", rating: "1")
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3), item("b.ARW", 4)])
        _ = await engine.apply(plan, resolutions: ["b.ARW": .keepApp]).results
        let names = try FileManager.default.contentsOfDirectory(atPath: photos.path(percentEncoded: false)).sorted()
        #expect(names == ["a.xmp", "b.xmp"])
    }

    // MARK: - Conflicts

    @Test func `conflict resolutions on export`() async throws {
        for name in ["a", "b", "c", "d"] {
            try write("\(name).xmp", rating: "1")
        }
        let plan = try await engine.planExport(folder: photos, items: [
            item("a.ARW", 3), item("b.ARW", 3), item("c.ARW", 3), item("d.ARW", 3),
        ])
        #expect(plan.conflicts.count == 4)

        let results = await engine.apply(plan, resolutions: [
            "a.ARW": .keepApp, "b.ARW": .keepSidecar, "c.ARW": .skip,
        ]).results
        #expect(outcomes(results) == [
            "a.ARW": .written,
            "b.ARW": .importValue(rating(1)),
            "c.ARW": .skipped,
            "d.ARW": .skipped, // no resolution given
        ])
        #expect(try sidecarRating("a.xmp") == rating(3))
        #expect(try sidecarRating("b.xmp") == rating(1))
        // Only the written file is recorded; b waits for recordImported.
        #expect(try await Set(records().keys) == ["a.ARW"])
    }

    @Test func `keep app with an unrated app value writes 0`() async throws {
        try write("a.xmp", rating: "4")
        try await store.save(XMPFolderState(records: [
            "a.ARW": XMPExchangeRecord(rating: rating(3), sidecarDigest: "older"),
        ]), folder: photos)
        // Cleared in RawCull, changed in the editor: a conflict.
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", nil)])
        #expect(plan.entries.first?.action == .conflict)

        let results = await engine.apply(plan, resolutions: ["a.ARW": .keepApp]).results
        #expect(outcomes(results) == ["a.ARW": .written])
        #expect(try String(bytes: data("a.xmp"), encoding: .utf8)?.contains(#"xmp:Rating="0""#) == true)
        #expect(try await records()["a.ARW"]?.rating == nil)
        let again = try await engine.planExport(folder: photos, items: [item("a.ARW", nil)])
        // Both sides are now unrated and recorded as such.
        #expect(again.entries.first?.action == .unchanged)
    }

    @Test func `unrating in the app clears the sidecar on the next export`() async throws {
        _ = try await engine.apply(engine.planExport(folder: photos, items: [item("a.ARW", 3)]))
        #expect(try String(bytes: data("a.xmp"), encoding: .utf8)?.contains(#"xmp:Rating="3""#) == true)

        // Cleared in RawCull; the sidecar is as the last export left it.
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", nil)])
        #expect(plan.entries.first?.action == .clearSidecarRating)
        let results = await engine.apply(plan).results
        #expect(outcomes(results) == ["a.ARW": .written])
        #expect(try String(bytes: data("a.xmp"), encoding: .utf8)?.contains(#"xmp:Rating="0""#) == true)
        #expect(try await records()["a.ARW"]?.rating == nil)

        let again = try await engine.planExport(folder: photos, items: [item("a.ARW", nil)])
        #expect(again.entries.first?.action == .unchanged)
        let importAgain = try await engine.planImport(folder: photos, items: [item("a.ARW", nil)])
        #expect(importAgain.entries.first?.action == .unchanged)
    }

    @Test func `a forged clear for a missing sidecar fails as stale`() async {
        let plan = XMPExchangePlan(folder: photos, direction: .export, naming: .replaceExtension, entries: [
            XMPPlanEntry(
                fileName: "a.ARW",
                sidecarName: "a.xmp",
                appRating: nil,
                sidecarRating: nil,
                action: .clearSidecarRating,
                observedSidecarDigest: nil,
            ),
        ])
        #expect(await outcomes(engine.apply(plan).results) == ["a.ARW": .failed(.staleSidecar)])
        #expect(!FileManager.default.fileExists(atPath: photos.appending(path: "a.xmp").path(percentEncoded: false)))
    }

    @Test func `keep app on import writes nothing`() async throws {
        try write("a.xmp", rating: "1")
        let before = try data("a.xmp")
        let plan = try await engine.planImport(folder: photos, items: [item("a.ARW", 3)])
        let results = await engine.apply(plan, resolutions: ["a.ARW": .keepApp]).results
        #expect(outcomes(results) == ["a.ARW": .skipped])
        #expect(try data("a.xmp") == before)
    }

    // MARK: - Import

    @Test func `import returns values and records only after recordImported`() async throws {
        try write("a.xmp", rating: "5")
        try write("b.xmp", rating: "0")
        let plan = try await engine.planImport(folder: photos, items: [item("a.ARW", nil), item("b.ARW", nil)])
        let results = await engine.apply(plan).results
        #expect(outcomes(results) == ["a.ARW": .importValue(rating(5)), "b.ARW": .skipped])
        #expect(try await records().isEmpty)

        try await engine.recordImported(results, in: plan)
        let expected = try XMPExchangeRecord(rating: rating(5), sidecarDigest: SidecarDigest.sha256(data("a.xmp")))
        #expect(try await records()["a.ARW"] == expected)

        // The host stored 5: both sides now agree.
        let again = try await engine.planImport(folder: photos, items: [item("a.ARW", 5)])
        #expect(again.entries.first?.action == .unchanged)
    }

    @Test func `a cleared rating imports as nil and records as unrated`() async throws {
        try write("a.xmp", rating: "0")
        try await store.save(XMPFolderState(records: [
            "a.ARW": XMPExchangeRecord(rating: rating(3), sidecarDigest: "older"),
        ]), folder: photos)
        let plan = try await engine.planImport(folder: photos, items: [item("a.ARW", 3)])
        let results = await engine.apply(plan).results
        #expect(outcomes(results) == ["a.ARW": .importValue(nil)])
        try await engine.recordImported(results, in: plan)
        #expect(try await records()["a.ARW"]?.rating == nil)
    }

    @Test func `import of a sidecar changed after planning is refused`() async throws {
        try write("a.xmp", rating: "5")
        let plan = try await engine.planImport(folder: photos, items: [item("a.ARW", nil)])
        try write("a.xmp", rating: "2")
        let results = await engine.apply(plan).results
        #expect(outcomes(results) == ["a.ARW": .failed(.staleSidecar)])
    }

    @Test func `keep sidecar from an export plan can be recorded too`() async throws {
        try write("a.xmp", rating: "1")
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3)])
        let results = await engine.apply(plan, resolutions: ["a.ARW": .keepSidecar]).results
        try await engine.recordImported(results, in: plan)
        #expect(try await records()["a.ARW"]?.rating == rating(1))
    }

    // MARK: - Unchanged and skipped

    @Test func `unchanged files record the sidecar's current bytes`() async throws {
        try write("a.xmp", rating: "3")
        let plan = try await engine.planExport(folder: photos, items: [item("a.ARW", 3)])
        #expect(plan.entries.first?.action == .unchanged)
        let results = await engine.apply(plan).results
        #expect(outcomes(results) == ["a.ARW": .unchanged])
        #expect(try await records()["a.ARW"]?.sidecarDigest == SidecarDigest.sha256(data("a.xmp")))
    }

    @Test func `skipped and failed entries pass through`() async throws {
        try Data("<broken".utf8).write(to: photos.appending(path: "b.xmp"))
        let plan = try await engine.planExport(folder: photos, items: [item("a.DNG", 3), item("b.ARW", 3)])
        let results = await engine.apply(plan).results
        #expect(outcomes(results)["a.DNG"] == .skipped)
        guard case .failed(.malformedXMP) = outcomes(results)["b.ARW"] else {
            Issue.record("expected malformedXMP")
            return
        }
        #expect(try await records().isEmpty)
    }
}

@Suite("Atomic writes")
struct AtomicFileWriterTests {
    @Test func `creating does not overwrite a file that appeared`() throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: "a.xmp")
        try Data("existing".utf8).write(to: url)
        #expect(throws: XMPExchangeError.staleSidecar) {
            try AtomicFileWriter.write(Data("new".utf8), to: url, replacing: false)
        }
        #expect(try Data(contentsOf: url) == Data("existing".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)) == ["a.xmp"])
    }

    @Test func `replacing swaps the content`() throws {
        let folder = try TemporaryFolder()
        let url = folder.url.appending(path: "a.xmp")
        try Data("old".utf8).write(to: url)
        try AtomicFileWriter.write(Data("new".utf8), to: url, replacing: true)
        #expect(try Data(contentsOf: url) == Data("new".utf8))
    }

    @Test func `a missing folder fails with writeFailed`() throws {
        let url = URL(filePath: "/nonexistent-\(UUID().uuidString)/a.xmp")
        #expect {
            try AtomicFileWriter.write(Data("x".utf8), to: url, replacing: false)
        } throws: { error in
            if case XMPExchangeError.writeFailed = error {
                true
            } else {
                false
            }
        }
    }
}
