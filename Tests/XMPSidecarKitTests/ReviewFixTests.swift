import Foundation
import Testing
@testable import XMPSidecarKit

/// Regressions for the 1.0.0 review findings.
@Suite("Review fixes")
struct ReviewFixTests {
    private let folder: TemporaryFolder
    private let photos: URL
    private let store: JSONFileExchangeStateStore
    private let engine: XMPExchangeEngine
    private static let when = Date(timeIntervalSince1970: 1_796_375_523)

    init() throws {
        folder = try TemporaryFolder()
        photos = folder.url.appending(path: "owls", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        store = JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json"))
        engine = XMPExchangeEngine(naming: .replaceExtension, store: store, now: { Self.when })
    }

    private static let twoDescriptions = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:xmpMM="http://ns.adobe.com/xap/1.0/mm/"
        xmpMM:DocumentID="doc-1"/>
      <rdf:Description rdf:about=""
        xmlns:xmp="http://ns.adobe.com/xap/1.0/"
        xmp:CreatorTool="Editor"/>
     </rdf:RDF>
    </x:xmpmeta>
    """

    /// 1
    @Test func `the rating goes to the Description that binds xmp, not xmpMM`() throws {
        let patched = try XMPSidecarPatcher.updatedSidecar(
            from: Data(Self.twoDescriptions.utf8),
            rating: #require(XMPRating(3)),
            metadataDate: Self.when,
        )
        let text = String(decoding: patched, as: UTF8.self)
        let mm = try #require(text.range(of: "xmpMM:DocumentID"))
        let rating = try #require(text.range(of: "xmp:Rating=\"3\""))
        let creator = try #require(text.range(of: "xmp:CreatorTool"))
        #expect(rating.lowerBound > mm.lowerBound)
        #expect(rating.lowerBound > creator.lowerBound)
    }

    @Test func `an xmpMM declaration on an ancestor does not count as xmp`() throws {
        let text = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" xmlns:xmpMM="http://ns.adobe.com/xap/1.0/mm/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmpMM:DocumentID="doc-1"/>
          <rdf:Description rdf:about="">
           <xmp:CreatorTool xmlns:xmp="http://ns.adobe.com/xap/1.0/">Editor</xmp:CreatorTool>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        // `xmp` is bound only inside the second Description, so the first one
        // needs its own declaration under a free prefix.
        let patched = try XMPSidecarPatcher.updatedSidecar(
            from: Data(text.utf8),
            rating: #require(XMPRating(2)),
            metadataDate: Self.when,
        )
        #expect(try XMPSidecarReader.read(patched).rating == XMPRating(2))
        let result = String(decoding: patched, as: UTF8.self)
        #expect(result.contains(#"xmpMM:DocumentID="doc-1" xmlns:xmp1="http://ns.adobe.com/xap/1.0/" xmp1:Rating="2""#))
    }

    /// 2
    @Test func `a symbolic link sidecar plans as failed, not as a new sidecar`() async throws {
        let target = folder.url.appending(path: "elsewhere.xmp")
        try Data(Self.twoDescriptions.utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: photos.appending(path: "IMG_1.xmp"), withDestinationURL: target)
        try FileManager.default.createDirectory(at: photos.appending(path: "IMG_2.xmp"), withIntermediateDirectories: false)

        let plan = try await engine.planExport(folder: photos, items: [
            XMPExchangeItem(fileName: "IMG_1.ARW", appRating: XMPRating(3)),
            XMPExchangeItem(fileName: "IMG_2.ARW", appRating: XMPRating(3)),
        ])
        for entry in plan.entries {
            guard case .failed(.unreadableSidecar) = entry.action else {
                Issue.record("\(entry.fileName) planned as \(entry.action)")
                continue
            }
        }
        // The copy list still lists regular files only.
        #expect(engine.existingSidecarNames(for: ["IMG_1.ARW", "IMG_2.ARW"], in: photos).isEmpty)
    }

    /// 3
    @Test func `a failed state save still hands back the results`() async throws {
        let failing = XMPExchangeEngine(naming: .replaceExtension, store: FailingSaveStore(), now: { Self.when })
        let plan = try await failing.planExport(folder: photos, items: [
            XMPExchangeItem(fileName: "IMG_1.ARW", appRating: XMPRating(4)),
        ])
        do {
            _ = try await failing.apply(plan)
            Issue.record("apply did not throw")
        } catch let error as XMPStateSaveError {
            #expect(error.results.map(\.outcome) == [.written])
            #expect(error.error == .stateStoreFailed("disk full"))
        }
        #expect(FileManager.default.fileExists(atPath: photos.appending(path: "IMG_1.xmp").path(percentEncoded: false)))
    }

    /// 4
    @Test func `concurrent merges into one folder keep every record`() async throws {
        let store = store
        let photos = photos
        try await withThrowingTaskGroup { group in
            for index in 0 ..< 50 {
                group.addTask {
                    let record = XMPExchangeRecord(rating: XMPRating(3), sidecarDigest: "d\(index)")
                    try await store.merge(["IMG_\(index).ARW": record], folder: photos)
                }
            }
            try await group.waitForAll()
        }
        #expect(try await store.load(folder: photos).records.count == 50)
    }

    /// 5
    @Test func `decoding refuses an out-of-range rating and keeps the 1.0.0 shape`() throws {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(XMPRating.self, from: Data(#"{"value":99}"#.utf8))
        }
        let encoded = try JSONEncoder().encode(#require(XMPRating(3)))
        #expect(String(decoding: encoded, as: UTF8.self) == #"{"value":3}"#)
        #expect(try JSONDecoder().decode(XMPRating.self, from: encoded) == XMPRating(3))
    }

    /// 6
    @Test func `a forged sidecar name cannot leave the folder`() async throws {
        let entry = XMPPlanEntry(
            fileName: "IMG_1.ARW",
            sidecarName: "../escaped.xmp",
            appRating: XMPRating(3),
            sidecarRating: nil,
            action: .createSidecar,
            observedSidecarDigest: nil,
        )
        let plan = XMPExchangePlan(folder: photos, direction: .export, naming: .replaceExtension, entries: [entry])
        let results = try await engine.apply(plan)
        guard case .failed(.writeFailed) = results.first?.outcome else {
            Issue.record("applied as \(String(describing: results.first?.outcome))")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "escaped.xmp").path(percentEncoded: false)))
    }

    @Test func `a file name with a path plans as failed`() async throws {
        let plan = try await engine.planExport(folder: photos, items: [
            XMPExchangeItem(fileName: "../x/IMG.ARW", appRating: XMPRating(3)),
        ])
        guard case .failed(.unreadableSidecar) = plan.entries.first?.action else {
            Issue.record("planned as \(String(describing: plan.entries.first?.action))")
            return
        }
    }

    /// 9
    @Test func `CRLF files get CRLF line breaks in inserted attributes`() throws {
        let text = Self.twoDescriptions.replacingOccurrences(of: "\n", with: "\r\n")
        let patched = try XMPSidecarPatcher.patch(Data(text.utf8), ratingText: "3", dateText: "2026-12-04T10:12:03Z")
        let result = String(decoding: patched, as: UTF8.self)
        #expect(result.contains("xmp:CreatorTool=\"Editor\"\r\n    xmp:Rating=\"3\"\r\n    xmp:MetadataDate="))
        #expect(!result.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    @Test func `CRLF element ratings get a CRLF neighbour`() throws {
        let text = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/">
           <xmp:Rating>1</xmp:Rating>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let patched = try XMPSidecarPatcher.patch(Data(text.utf8), ratingText: "3", dateText: "D")
        let result = String(decoding: patched, as: UTF8.self)
        #expect(result.contains("<xmp:Rating>3</xmp:Rating>\r\n   <xmp:MetadataDate>D</xmp:MetadataDate>"))
    }

    /// 10
    @Test(arguments: ["0x3", "3e0", "0x1p1", "inf", "nan"])
    func `hex and exponent ratings are refused`(text: String) {
        #expect(XMPRating(xmpText: text) == nil)
    }

    @Test(arguments: [("+3", 3), ("3.", 3), ("-1.0", -1)])
    func `plain decimal forms are accepted`(text: String, expected: Int) {
        #expect(XMPRating(xmpText: text)?.value == expected)
    }
}

/// Loads an empty state and fails every save.
private struct FailingSaveStore: XMPExchangeStateStore {
    func load(folder _: URL) async throws -> XMPFolderState {
        XMPFolderState()
    }

    func save(_: XMPFolderState, folder _: URL) async throws {
        throw XMPExchangeError.stateStoreFailed("disk full")
    }
}
