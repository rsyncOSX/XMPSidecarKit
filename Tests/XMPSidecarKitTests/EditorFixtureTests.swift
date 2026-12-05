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

    // MARK: - DxO PhotoLab sidecar after an in-place edit by XMPSidecarKit

    private static let dxoEdited = "dxo-photolab-kit-edited-5.xmp"
    private static let dxoEditedDate = "2026-12-04T20:16:07+01:00"

    @Test func `DxO edited in place: reads as 5 stars with the written date`() throws {
        let snapshot = try XMPSidecarReader.read(fixture(Self.dxoEdited))
        #expect(snapshot.rating == XMPRating(5))
        #expect(snapshot.metadataDate == Self.dxoEditedDate)
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.formIssue == nil)
        let paths = try XMPSidecarReader.properties(of: fixture(Self.dxoEdited)).map(\.path)
        #expect(paths.contains { $0.hasPrefix("dc:subject") })
        #expect(paths.contains { $0.hasPrefix("lr:hierarchicalSubject") })
    }

    @Test func `DxO edited in place: differs from the DxO original only in rating and date`() throws {
        // Both files come from the same shoot; the capture time is the only
        // other difference, because they belong to different photos.
        let original = try #require(String(data: fixture(Self.dxo), encoding: .utf8))
        let edited = try #require(String(data: fixture(Self.dxoEdited), encoding: .utf8))
        let restored = edited
            .replacingOccurrences(
                of: "         <xmp:Rating>5</xmp:Rating>\n         <xmp:MetadataDate>\(Self.dxoEditedDate)</xmp:MetadataDate>\n",
                with: "         <xmp:Rating>0</xmp:Rating>\n",
            )
            .replacingOccurrences(of: "2023-10-04T10:51:36.118+01:00", with: "2023-10-04T10:50:50.61+01:00")
        #expect(restored != edited)
        #expect(restored == original)
    }

    @Test func `DxO edited in place: a second edit replaces the date it wrote`() throws {
        let data = try fixture(Self.dxoEdited)
        let before = try #require(String(data: data, encoding: .utf8))
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(3)),
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        let expected = before
            .replacingOccurrences(of: "<xmp:Rating>5</xmp:Rating>", with: "<xmp:Rating>3</xmp:Rating>")
            .replacingOccurrences(of: Self.dxoEditedDate, with: Self.whenText)
        #expect(expected != before)
        #expect(String(data: after, encoding: .utf8) == expected)
    }

    @Test func `DxO edited in place: imports 5 stars into an unrated app`() async throws {
        let folder = try TemporaryFolder()
        let photos = folder.url.appending(path: "moskus", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try fixture(Self.dxoEdited).write(to: photos.appending(path: "DSC06795.xmp"))
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
            now: { Self.when },
            timeZone: Self.oslo,
        )
        let unrated = [XMPExchangeItem(fileName: "DSC06795.ARW", appRating: nil)]
        let plan = try await engine.planImport(folder: photos, items: unrated)
        #expect(plan.entries.map(\.action) == [.importRating(XMPRating(5))])
    }

    // MARK: - ExifTool sidecar with Lightroom develop settings

    private static let exiftool = "exiftool-13.65-rating-element-4.xmp"

    private func patchedExifTool(to rating: XMPRating) throws -> (before: String, after: String) {
        let before = try fixture(Self.exiftool)
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: before,
            rating: rating,
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        return try (#require(String(data: before, encoding: .utf8)), #require(String(data: after, encoding: .utf8)))
    }

    @Test func `ExifTool: reads 4 stars from the third description block`() throws {
        let snapshot = try XMPSidecarReader.read(fixture(Self.exiftool))
        #expect(snapshot.rating == XMPRating(4))
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.formIssue == nil)
        #expect(snapshot.metadataDate == nil)
        #expect(snapshot.microsoftPhotoRating == nil)
        let paths = try XMPSidecarReader.properties(of: fixture(Self.exiftool)).map(\.path)
        #expect(paths.contains { $0.hasPrefix("dc:subject") })
        #expect(paths.contains { $0.hasPrefix("crs:Exposure2012") })
        #expect(paths.contains { $0.hasPrefix("xmp:Label") })
    }

    @Test func `ExifTool: only the rating changes and the date goes into the xmp block`() throws {
        let (before, after) = try patchedExifTool(to: #require(XMPRating(5)))
        let expected = before.replacingOccurrences(
            of: "  <xmp:Rating>4</xmp:Rating>\n",
            with: "  <xmp:Rating>5</xmp:Rating>\n  <xmp:MetadataDate>\(Self.whenText)</xmp:MetadataDate>\n",
        )
        #expect(expected != before)
        #expect(after == expected)
        // ExifTool's packet wrapper, with the BOM inside begin='' and no
        // final line break, stays as it is.
        #expect(after.hasPrefix("<?xpacket begin='\u{FEFF}' id='W5M0MpCehiHzreSzNTczkc9d'?>"))
        #expect(after.hasSuffix("<?xpacket end='w'?>"))
    }

    @Test func `ExifTool: a reject and a clear round-trip`() throws {
        let (_, rejected) = try patchedExifTool(to: #require(XMPRating(-1)))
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

    @Test func `ExifTool: import, rate in the app, export`() async throws {
        let folder = try TemporaryFolder()
        let photos = folder.url.appending(path: "exiftool", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let sidecar = photos.appending(path: "photo.xmp")
        try fixture(Self.exiftool).write(to: sidecar)
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
            now: { Self.when },
            timeZone: Self.oslo,
        )

        let unrated = [XMPExchangeItem(fileName: "photo.ARW", appRating: nil)]
        let importPlan = try await engine.planImport(folder: photos, items: unrated)
        #expect(importPlan.entries.map(\.action) == [.importRating(XMPRating(4))])
        let imported = await engine.apply(importPlan).results
        try await engine.recordImported(imported, in: importPlan)

        let rated = [XMPExchangeItem(fileName: "photo.ARW", appRating: XMPRating(2))]
        let export = try await engine.planExport(folder: photos, items: rated)
        #expect(export.entries.map(\.action) == [.updateSidecar])
        #expect(await engine.apply(export).results.map(\.outcome) == [.written])
        let written = try String(contentsOf: sidecar, encoding: .utf8)
        #expect(written.contains("<xmp:Rating>2</xmp:Rating>"))
        #expect(written.contains("<xmp:Label>Red</xmp:Label>"))
        #expect(written.contains("<crs:Exposure2012>+0.50</crs:Exposure2012>"))
    }

    // MARK: - Adobe Bridge sidecar (Camera Raw 19.0, Adobe XMP Core 7.0)

    private static let bridge = "adobe-bridge-rating-attribute-5.xmp"
    private static let bridgeDate = "2026-12-05T07:14:41+01:00"

    @Test func `Adobe Bridge: reads 5 stars and the date it wrote`() throws {
        let snapshot = try XMPSidecarReader.read(fixture(Self.bridge))
        #expect(snapshot.rating == XMPRating(5))
        #expect(snapshot.metadataDate == Self.bridgeDate)
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.formIssue == nil)
        #expect(snapshot.microsoftPhotoRating == nil)
        let paths = try XMPSidecarReader.properties(of: fixture(Self.bridge)).map(\.path)
        #expect(paths.contains("xmp:Label"))
        #expect(paths.contains { $0.hasPrefix("xmpMM:History") })
        #expect(paths.contains { $0.hasPrefix("exif:Flash") })
    }

    @Test func `Adobe Bridge: only the rating and date attributes change`() throws {
        let data = try fixture(Self.bridge)
        let before = try #require(String(data: data, encoding: .utf8))
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(3)),
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        let expected = before
            .replacingOccurrences(of: "   xmp:Rating=\"5\"\n", with: "   xmp:Rating=\"3\"\n")
            .replacingOccurrences(
                of: "   xmp:MetadataDate=\"\(Self.bridgeDate)\"\n",
                with: "   xmp:MetadataDate=\"\(Self.whenText)\"\n",
            )
        #expect(expected != before)
        #expect(String(data: after, encoding: .utf8) == expected)
    }

    @Test func `Adobe Bridge: a reject and a clear round-trip`() throws {
        let rejected = try XMPSidecarPatcher.updatedSidecar(
            from: fixture(Self.bridge),
            rating: #require(XMPRating(-1)),
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        #expect(try XMPSidecarReader.read(rejected).rating == XMPRating(-1))
        let cleared = try XMPSidecarPatcher.updatedSidecar(
            from: rejected,
            rating: .unrated,
            metadataDate: Self.when.addingTimeInterval(60),
            timeZone: Self.oslo,
        )
        let text = try #require(String(data: cleared, encoding: .utf8))
        #expect(text.contains(#"xmp:Rating="0""#))
        #expect(text.components(separatedBy: "xmp:MetadataDate=").count == 2)
        #expect(text.contains(#"xmp:MetadataDate="2026-12-04T10:13:03+01:00""#))
    }

    @Test func `Adobe Bridge: import, rate in the app, export`() async throws {
        let folder = try TemporaryFolder()
        let photos = folder.url.appending(path: "bridge", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let sidecar = photos.appending(path: "DSC06859.xmp")
        try fixture(Self.bridge).write(to: sidecar)
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
            now: { Self.when },
            timeZone: Self.oslo,
        )

        let unrated = [XMPExchangeItem(fileName: "DSC06859.ARW", appRating: nil)]
        let importPlan = try await engine.planImport(folder: photos, items: unrated)
        #expect(importPlan.entries.map(\.action) == [.importRating(XMPRating(5))])
        let imported = await engine.apply(importPlan).results
        try await engine.recordImported(imported, in: importPlan)

        let rated = [XMPExchangeItem(fileName: "DSC06859.ARW", appRating: XMPRating(2))]
        let export = try await engine.planExport(folder: photos, items: rated)
        #expect(export.entries.map(\.action) == [.updateSidecar])
        #expect(await engine.apply(export).results.map(\.outcome) == [.written])
        let written = try String(contentsOf: sidecar, encoding: .utf8)
        #expect(written.contains(#"xmp:Rating="2""#))
        #expect(written.contains(#"xmp:Label="Approved""#))
        #expect(written.contains(#"photoshop:LabelColor="green""#))
    }

    // MARK: - Reconstructed Lightroom Classic, Capture One and darktable

    /// One reconstructed sidecar: its rating and the exact lines a patch to
    /// 5 stars must change. Nothing else may differ.
    struct Reconstructed: Sendable, CustomTestStringConvertible {
        let file: String
        let rating: Int
        let metadataDate: String?
        let before: String
        let after: String

        var testDescription: String {
            file
        }
    }

    static let reconstructed: [Reconstructed] = [
        Reconstructed(
            file: "lightroom-classic-reconstructed.xmp",
            rating: 3,
            metadataDate: "2025-07-02T21:40:11+02:00",
            before: "   xmp:Rating=\"3\"\n   xmp:Label=\"Green\"\n   xmp:MetadataDate=\"2025-07-02T21:40:11+02:00\"\n",
            after: "   xmp:Rating=\"5\"\n   xmp:Label=\"Green\"\n   xmp:MetadataDate=\"\(whenText)\"\n",
        ),
        Reconstructed(
            file: "capture-one-reconstructed.xmp",
            rating: 4,
            metadataDate: nil,
            before: "         <xmp:Rating>4</xmp:Rating>\n",
            after: "         <xmp:Rating>5</xmp:Rating>\n         <xmp:MetadataDate>\(whenText)</xmp:MetadataDate>\n",
        ),
        Reconstructed(
            file: "darktable-reconstructed.ARW.xmp",
            rating: 2,
            metadataDate: nil,
            before: "   xmp:Rating=\"2\"\n",
            after: "   xmp:Rating=\"5\"\n   xmp:MetadataDate=\"\(whenText)\"\n",
        ),
    ]

    @Test(arguments: reconstructed)
    func `reconstructed editor sidecars read without issues`(_ sidecar: Reconstructed) throws {
        let snapshot = try XMPSidecarReader.read(fixture(sidecar.file))
        #expect(snapshot.rating == XMPRating(sidecar.rating))
        #expect(snapshot.formIssue == nil)
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.metadataDate == sidecar.metadataDate)
    }

    @Test(arguments: reconstructed)
    func `reconstructed editor sidecars change only rating and date`(_ sidecar: Reconstructed) throws {
        let data = try fixture(sidecar.file)
        let before = try #require(String(data: data, encoding: .utf8))
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(5)),
            metadataDate: Self.when,
            timeZone: Self.oslo,
        )
        #expect(before.contains(sidecar.before))
        #expect(String(data: after, encoding: .utf8) == before.replacingOccurrences(of: sidecar.before, with: sidecar.after))
    }

    @Test func `darktable: the sidecar beside IMG.ARW is IMG.ARW.xmp and round-trips`() async throws {
        let folder = try TemporaryFolder()
        let photos = folder.url.appending(path: "darktable", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try fixture("darktable-reconstructed.ARW.xmp").write(to: photos.appending(path: "_DSC1206.ARW.xmp"))
        // A Lightroom-style name beside it must not be picked up.
        try fixture("lightroom-classic-reconstructed.xmp").write(to: photos.appending(path: "_DSC1206.xmp"))
        let engine = XMPExchangeEngine(
            naming: .appendExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
            now: { Self.when },
            timeZone: Self.oslo,
        )

        let unrated = [XMPExchangeItem(fileName: "_DSC1206.ARW", appRating: nil)]
        let importPlan = try await engine.planImport(folder: photos, items: unrated)
        #expect(importPlan.entries.map(\.sidecarName) == ["_DSC1206.ARW.xmp"])
        #expect(importPlan.entries.map(\.action) == [.importRating(XMPRating(2))])
        let imported = await engine.apply(importPlan).results
        try await engine.recordImported(imported, in: importPlan)

        // Rated 4 in the app afterwards: export writes darktable's file only.
        let lightroomBefore = try Data(contentsOf: photos.appending(path: "_DSC1206.xmp"))
        let rated = [XMPExchangeItem(fileName: "_DSC1206.ARW", appRating: XMPRating(4))]
        let export = try await engine.planExport(folder: photos, items: rated)
        #expect(export.entries.map(\.action) == [.updateSidecar])
        #expect(await engine.apply(export).results.map(\.outcome) == [.written])
        let written = try String(contentsOf: photos.appending(path: "_DSC1206.ARW.xmp"), encoding: .utf8)
        #expect(written.contains(#"xmp:Rating="4""#))
        #expect(written.contains(#"darktable:operation="filmicrgb""#))
        #expect(try Data(contentsOf: photos.appending(path: "_DSC1206.xmp")) == lightroomBefore)
    }
}
