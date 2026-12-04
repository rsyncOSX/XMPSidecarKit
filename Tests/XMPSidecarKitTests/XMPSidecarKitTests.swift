import Foundation
import Testing
@testable import XMPSidecarKit

@Suite("XMP rating values")
struct XMPRatingTests {
    @Test(arguments: [-1, 0, 1, 3, 5])
    func `accepts valid values`(value: Int) {
        #expect(XMPRating(value)?.value == value)
    }

    @Test(arguments: [-2, 6, 100])
    func `rejects out of range`(value: Int) {
        #expect(XMPRating(value) == nil)
    }

    @Test(arguments: [("3", 3), (" 4 ", 4), ("-1", -1), ("2.0", 2)])
    func `parses sidecar text`(text: String, expected: Int) {
        #expect(XMPRating(xmpText: text)?.value == expected)
    }

    @Test(arguments: ["", "three", "2.5", "7", "-3"])
    func `rejects invalid sidecar text`(text: String) {
        #expect(XMPRating(xmpText: text) == nil)
    }

    @Test func `stars helper excludes reject and unrated`() {
        #expect(XMPRating.stars(0) == nil)
        #expect(XMPRating.stars(-1) == nil)
        #expect(XMPRating.stars(5)?.value == 5)
        #expect(XMPRating.reject.isReject)
        #expect(XMPRating.unrated.isUnrated)
    }
}

@Suite("Sidecar naming")
struct SidecarNamingTests {
    @Test func `replace extension`() {
        #expect(SidecarNaming.replaceExtension.sidecarName(for: "_DSC1234.ARW") == "_DSC1234.xmp")
        #expect(SidecarNaming.replaceExtension.sidecarName(for: "a.b.NEF") == "a.b.xmp")
    }

    @Test func `append extension`() {
        #expect(SidecarNaming.appendExtension.sidecarName(for: "_DSC1234.ARW") == "_DSC1234.ARW.xmp")
    }

    @Test func `existing sidecar names lists only files that exist`() throws {
        let folder = try TemporaryFolder()
        try Data("x".utf8).write(to: folder.url.appending(path: "a.xmp"))
        try FileManager.default.createDirectory(at: folder.url.appending(path: "c.xmp"), withIntermediateDirectories: false)

        let names = SidecarLocator.existingSidecarNames(
            for: ["a.ARW", "a.NEF", "b.ARW", "c.ARW"],
            in: folder.url,
            naming: .replaceExtension,
        )
        // a.ARW and a.NEF share a.xmp; b.xmp is missing; c.xmp is a folder.
        #expect(names == ["a.xmp"])
    }
}

@Suite("Exchange state store")
struct ExchangeStateStoreTests {
    @Test func `round trips per folder`() async throws {
        let folder = try TemporaryFolder()
        let fileURL = folder.url.appending(path: "state/xmp-exchange.json")
        let photos = URL(filePath: "/Photos/2026/owls/", directoryHint: .isDirectory)
        let other = URL(filePath: "/Photos/2026/hawks/", directoryHint: .isDirectory)

        let store = JSONFileExchangeStateStore(fileURL: fileURL)
        #expect(try await store.load(folder: photos).records.isEmpty)

        let state = XMPFolderState(records: [
            "_DSC1.ARW": XMPExchangeRecord(rating: XMPRating(3), sidecarDigest: "abc"),
            "_DSC2.ARW": XMPExchangeRecord(rating: nil, sidecarDigest: "def"),
        ])
        try await store.save(state, folder: photos)

        let reopened = JSONFileExchangeStateStore(fileURL: fileURL)
        #expect(try await reopened.load(folder: photos) == state)
        #expect(try await reopened.load(folder: other).records.isEmpty)
    }
}

@Suite("Fixtures")
struct FixtureTests {
    @Test(arguments: ["rating-attribute.xmp", "rating-element.xmp", "no-rating.xmp", "malformed.xmp"])
    func `fixtures are bundled`(name: String) throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        #expect(try !Data(contentsOf: url).isEmpty)
    }

    @Test func `digest is stable hex`() {
        let digest = SidecarDigest.sha256(Data("abc".utf8))
        #expect(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

@Suite("Engine scaffold")
struct EngineScaffoldTests {
    @Test func `planning is not implemented yet`() async throws {
        let folder = try TemporaryFolder()
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
        )
        await #expect(throws: XMPExchangeError.notImplemented("planExport")) {
            _ = try await engine.planExport(folder: folder.url, items: [])
        }
    }
}

struct TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "XMPSidecarKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
