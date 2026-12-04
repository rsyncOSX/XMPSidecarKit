import Foundation
import Testing
@testable import XMPSidecarKit

/// Sidecars written by real editors, kept byte for byte.
@Suite("Editor sidecars")
struct EditorFixtureTests {
    private static let dxo = "dxo-photolab-rating-element-0.xmp"
    private static let when = Date(timeIntervalSince1970: 1_796_375_523)
    private static let whenText = "2026-12-04T10:12:03+01:00"
    private static let oslo = TimeZone(identifier: "Europe/Oslo") ?? .current

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    private func patched(to value: Int) throws -> (before: String, after: String) {
        let before = try fixture(Self.dxo)
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: before,
            rating: #require(XMPRating(value)),
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        return try (#require(String(data: before, encoding: .utf8)), #require(String(data: after, encoding: .utf8)))
    }

    @Test func `DxO PhotoLab: reads as unrated with nothing to refuse`() throws {
        let snapshot = try XMPSidecarReader.read(fixture(Self.dxo))
        #expect(snapshot.rating == .unrated)
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.formIssue == nil)
        #expect(snapshot.metadataDate == nil)
        #expect(snapshot.microsoftPhotoRating == nil)
        let paths = try XMPSidecarReader.properties(of: fixture(Self.dxo)).map(\.path)
        #expect(paths.contains { $0.hasPrefix("dc:subject") })
        #expect(paths.contains { $0.hasPrefix("lr:hierarchicalSubject") })
    }

    @Test func `DxO PhotoLab: only the rating changes and the date is added as an element`() throws {
        let (before, after) = try patched(to: 4)
        let expected = before.replacingOccurrences(
            of: "         <xmp:Rating>0</xmp:Rating>\n",
            with: "         <xmp:Rating>4</xmp:Rating>\n         <xmp:MetadataDate>\(Self.whenText)</xmp:MetadataDate>\n",
        )
        #expect(expected != before)
        #expect(after == expected)
        // The packet wrapper, the blank description and the missing final
        // line break are DxO's and stay as they are.
        #expect(after.hasPrefix("<?xpacket begin="))
        #expect(after.hasSuffix(#"<?xpacket end="w"?>"#))
    }

    @Test func `DxO PhotoLab: a reject and a clear round-trip`() throws {
        let (_, rejected) = try patched(to: -1)
        #expect(rejected.contains("<xmp:Rating>-1</xmp:Rating>"))

        let cleared = try XMPSidecarPatcher.updatedSidecar(
            from: Data(rejected.utf8),
            rating: .unrated,
            metadataDate: Self.when.addingTimeInterval(60),
            timeZone: Self.oslo,
        )
        let text = try #require(String(data: cleared, encoding: .utf8))
        #expect(text.contains("<xmp:Rating>0</xmp:Rating>"))
        #expect(text.components(separatedBy: "<xmp:MetadataDate>").count == 2)
        #expect(text.contains("<xmp:MetadataDate>2026-12-04T10:13:03+01:00</xmp:MetadataDate>"))
    }

    @Test func `DxO PhotoLab: export, edit in the editor, import`() async throws {
        let folder = try TemporaryFolder()
        let photos = folder.url.appending(path: "moskus", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let sidecar = photos.appending(path: "DSC06780.xmp")
        try fixture(Self.dxo).write(to: sidecar)
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
            now: { Self.when },
            timeZone: Self.oslo,
        )

        // DxO's 0 is no rating: nothing to import, and the app's 3 is exported.
        let unrated = [XMPExchangeItem(fileName: "DSC06780.ARW", appRating: nil)]
        #expect(try await engine.planImport(folder: photos, items: unrated).entries.map(\.action)
            == [.skipped(.noSidecarRating)])
        let rated = [XMPExchangeItem(fileName: "DSC06780.ARW", appRating: XMPRating(3))]
        let export = try await engine.planExport(folder: photos, items: rated)
        #expect(export.entries.map(\.action) == [.updateSidecar])
        #expect(await engine.apply(export).results.map(\.outcome) == [.written])

        // The editor sets 5 stars in its own element form.
        let edited = try String(contentsOf: sidecar, encoding: .utf8)
            .replacingOccurrences(of: "<xmp:Rating>3</xmp:Rating>", with: "<xmp:Rating>5</xmp:Rating>")
        try Data(edited.utf8).write(to: sidecar)
        let importPlan = try await engine.planImport(folder: photos, items: rated)
        #expect(importPlan.entries.map(\.action) == [.importRating(XMPRating(5))])
    }
}
