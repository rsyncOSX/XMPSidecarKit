import Foundation
import Testing
@testable import XMPSidecarKit

@Suite("Sidecar format policy")
struct SidecarFormatPolicyTests {
    @Test(arguments: ["_DSC1.ARW", "_DSC1.arw", "a.NEF", "a.CR3", "a.RAF", "a.ORF", "a.RW2", "a.PEF"])
    func `proprietary RAW gets a sidecar`(fileName: String) {
        #expect(SidecarFormatPolicy.proprietaryRAW.usesSidecar(fileName: fileName))
    }

    @Test(arguments: ["a.DNG", "a.dng", "a.JPG", "a.jpeg", "a.TIF", "a.HEIC", "a.png", "noextension"])
    func `embedded XMP formats get no sidecar`(fileName: String) {
        #expect(!SidecarFormatPolicy.proprietaryRAW.usesSidecar(fileName: fileName))
    }

    @Test func `custom policy lower-cases extensions`() {
        let policy = SidecarFormatPolicy(sidecarExtensions: ["ARW"])
        #expect(policy.usesSidecar(fileName: "x.arw"))
    }
}

@Suite("Sidecar assignment")
struct SidecarAssignerTests {
    @Test func `RAW owns the sidecar in a RAW and JPEG pair`() {
        // JPEG listed first: the RAW file still owns the sidecar.
        let result = SidecarAssigner.assign(
            ["_DSC1.JPG", "_DSC1.ARW", "_DSC2.ARW"],
            naming: .replaceExtension,
            formats: .proprietaryRAW,
        )
        #expect(result["_DSC1.ARW"] == .owns(sidecarName: "_DSC1.xmp"))
        #expect(result["_DSC1.JPG"] == .sharedWith(owner: "_DSC1.ARW"))
        #expect(result["_DSC2.ARW"] == .owns(sidecarName: "_DSC2.xmp"))
    }

    @Test func `two RAW files with one base name share by first owner`() {
        let result = SidecarAssigner.assign(["a.ARW", "a.NEF"], naming: .replaceExtension, formats: .proprietaryRAW)
        #expect(result["a.ARW"] == .owns(sidecarName: "a.xmp"))
        #expect(result["a.NEF"] == .sharedWith(owner: "a.ARW"))
    }

    @Test func `append naming keeps pairs apart`() {
        let result = SidecarAssigner.assign(["a.ARW", "a.JPG"], naming: .appendExtension, formats: .proprietaryRAW)
        #expect(result["a.ARW"] == .owns(sidecarName: "a.ARW.xmp"))
        #expect(result["a.JPG"] == .embeddedXMPFormat)
    }

    @Test func `DNG alone is an embedded XMP format`() {
        let result = SidecarAssigner.assign(["a.DNG"], naming: .replaceExtension, formats: .proprietaryRAW)
        #expect(result["a.DNG"] == .embeddedXMPFormat)
    }

    @Test func `names differing only in case collide`() {
        let result = SidecarAssigner.assign(["a.ARW", "A.NEF"], naming: .replaceExtension, formats: .proprietaryRAW)
        #expect(result["A.NEF"] == .sharedWith(owner: "a.ARW"))
    }
}

@Suite("Sidecar lookup")
struct SidecarLocatorTests {
    @Test func `lists existing sidecars owned by RAW files`() throws {
        let folder = try TemporaryFolder()
        try Data("x".utf8).write(to: folder.url.appending(path: "a.xmp"))
        try Data("x".utf8).write(to: folder.url.appending(path: "d.xmp"))
        try FileManager.default.createDirectory(at: folder.url.appending(path: "c.xmp"), withIntermediateDirectories: false)

        let names = SidecarLocator.existingSidecarNames(
            for: ["a.ARW", "a.JPG", "b.ARW", "c.ARW", "d.DNG"],
            in: folder.url,
            naming: .replaceExtension,
        )
        // a.xmp once (a.JPG shares it); b.xmp missing; c.xmp is a folder; d.DNG gets no sidecar.
        #expect(names == ["a.xmp"])
    }

    @Test func `finds an upper-case sidecar and returns its name on disk`() throws {
        let folder = try TemporaryFolder()
        try Data("x".utf8).write(to: folder.url.appending(path: "_DSC1.XMP"))

        #expect(SidecarLocator.existingSidecarNames(
            for: ["_DSC1.ARW"],
            in: folder.url,
            naming: .replaceExtension,
        ) == ["_DSC1.XMP"])
        #expect(SidecarLocator.existingSidecarName(
            for: "_DSC1.ARW",
            in: folder.url,
            naming: .replaceExtension,
        ) == "_DSC1.XMP")
    }

    @Test func `engine uses its format policy`() throws {
        let folder = try TemporaryFolder()
        try Data("x".utf8).write(to: folder.url.appending(path: "a.xmp"))
        let engine = XMPExchangeEngine(
            naming: .replaceExtension,
            formats: SidecarFormatPolicy(sidecarExtensions: ["nef"]),
            store: JSONFileExchangeStateStore(fileURL: folder.url.appending(path: "state.json")),
        )
        #expect(engine.existingSidecarNames(for: ["a.ARW"], in: folder.url).isEmpty)
        #expect(engine.existingSidecarNames(for: ["a.NEF"], in: folder.url) == ["a.xmp"])
    }
}

@Suite("XMP values")
struct XMPValueTests {
    @Test func `metadata date uses colon offset`() throws {
        let date = Date(timeIntervalSince1970: 1_796_375_523) // 2026-12-04T09:12:03Z
        let oslo = try #require(TimeZone(identifier: "Europe/Oslo"))
        #expect(XMPDate.string(from: date, timeZone: oslo) == "2026-12-04T10:12:03+01:00")
    }

    @Test func `metadata date in UTC`() throws {
        let date = Date(timeIntervalSince1970: 1_796_375_523)
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(XMPDate.string(from: date, timeZone: utc) == "2026-12-04T09:12:03Z")
    }

    @Test func `namespace constants`() {
        #expect(XMPNamespace.xmp == "http://ns.adobe.com/xap/1.0/")
        #expect(XMPNamespace.rating == "Rating")
    }

    @Test func `plan entries default to no notices`() {
        let entry = XMPPlanEntry(
            fileName: "a.ARW",
            sidecarName: "a.xmp",
            appRating: XMPRating(3),
            sidecarRating: nil,
            action: .createSidecar,
            observedSidecarDigest: nil,
        )
        #expect(entry.notices.isEmpty)
    }
}
