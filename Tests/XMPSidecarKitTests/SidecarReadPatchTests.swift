import Foundation
import Testing
@testable import XMPSidecarKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    return try Data(contentsOf: url)
}

private let oslo = TimeZone(identifier: "Europe/Oslo") ?? .current
private let when = Date(timeIntervalSince1970: 1_796_375_523) // 2026-12-04T10:12:03+01:00
private let whenText = "2026-12-04T10:12:03+01:00"

private func string(_ data: Data) -> String {
    String(bytes: data, encoding: .utf8) ?? ""
}

/// The text with the first occurrence of each pair replaced, for byte-exact comparisons.
private func replacing(_ data: Data, _ pairs: [(String, String)]) -> String {
    var text = string(data)
    for (old, new) in pairs {
        if let range = text.range(of: old) {
            text.replaceSubrange(range, with: new)
        }
    }
    return text
}

@Suite("Reading sidecars")
struct SidecarReaderTests {
    @Test(arguments: [
        ("rating-attribute.xmp", 3), ("rating-element.xmp", -1), ("xap-prefix.xmp", 4),
        ("utf8-bom.xmp", 5), ("microsoft-photo-rating.xmp", 3),
    ])
    func `reads the rating by namespace`(name: String, expected: Int) throws {
        let snapshot = try XMPSidecarReader.read(fixture(name))
        #expect(snapshot.rating == XMPRating(expected))
        #expect(snapshot.unsupportedRatingText == nil)
        #expect(snapshot.formIssue == nil)
    }

    @Test func `no rating`() throws {
        let snapshot = try XMPSidecarReader.read(fixture("no-rating.xmp"))
        #expect(snapshot.rating == nil)
        #expect(snapshot.unsupportedRatingText == nil)
    }

    @Test func `decimal rating is unsupported, not invalid`() throws {
        let snapshot = try XMPSidecarReader.read(fixture("rating-decimal.xmp"))
        #expect(snapshot.rating == nil)
        #expect(snapshot.unsupportedRatingText == "2.5")
    }

    @Test func `reads the metadata date and Windows rating`() throws {
        #expect(try XMPSidecarReader.read(fixture("xap-prefix.xmp")).metadataDate == "2019-03-02T08:00:00+01:00")
        #expect(try XMPSidecarReader.read(fixture("microsoft-photo-rating.xmp")).microsoftPhotoRating == "50")
    }

    @Test(arguments: ["rating-duplicated.xmp", "rating-resource-form.xmp"])
    func `forms ImageIO flattens are flagged`(name: String) throws {
        // ImageIO reports a single rating for both; the text scan catches them.
        let snapshot = try XMPSidecarReader.read(fixture(name))
        #expect(snapshot.formIssue != nil)
    }

    @Test func `malformed XML throws`() {
        #expect(throws: XMPExchangeError.self) {
            try XMPSidecarReader.read(fixture("malformed.xmp"))
        }
    }

    @Test func `a sidecar cut off before its rating throws`() {
        // ImageIO alone reads this as a sidecar without a rating.
        #expect {
            try XMPSidecarReader.read(fixture("dxo-photolab-truncated.xmp"))
        } throws: { error in
            guard case let .malformedXMP(message)? = error as? XMPExchangeError else { return false }
            return message.contains("incomplete")
        }
    }

    @Test func `empty data throws`() {
        #expect(throws: XMPExchangeError.malformedXMP("the file is empty")) {
            try XMPSidecarReader.read(Data())
        }
    }

    @Test func `digest is of the bytes`() throws {
        let data = try fixture("rating-attribute.xmp")
        #expect(try XMPSidecarReader.read(data).digest == SidecarDigest.sha256(data))
    }
}

@Suite("Patching sidecars")
struct SidecarPatchTests {
    private func update(_ name: String, to value: Int) throws -> (before: Data, after: Data) {
        let before = try fixture(name)
        let rating = try #require(XMPRating(value))
        let after = try XMPSidecarPatcher.updatedSidecar(from: before, rating: rating, metadataDate: when, timeZone: oslo)
        return (before, after)
    }

    @Test func `attribute rating: only the value changes and the date is added beside it`() throws {
        let (before, after) = try update("rating-attribute.xmp", to: 5)
        let expected = replacing(before, [(
            #"    xmp:Rating="3""#,
            #"    xmp:Rating="5"\#n    xmp:MetadataDate="\#(whenText)""#,
        )])
        #expect(string(after) == expected)
        #expect(after.starts(with: Data("<?xpacket".utf8)) == before.starts(with: Data("<?xpacket".utf8)))
    }

    @Test func `element rating: element form and indentation are kept`() throws {
        let (before, after) = try update("rating-element.xmp", to: 2)
        let expected = replacing(before, [(
            "   <xmp:Rating>-1</xmp:Rating>",
            "   <xmp:Rating>2</xmp:Rating>\n   <xmp:MetadataDate>\(whenText)</xmp:MetadataDate>",
        )])
        #expect(string(after) == expected)
    }

    @Test func `xap prefix: both values replaced under the file's own prefix`() throws {
        let (before, after) = try update("xap-prefix.xmp", to: 1)
        let expected = replacing(before, [
            (#"xap:Rating="4""#, #"xap:Rating="1""#),
            (#"xap:MetadataDate="2019-03-02T08:00:00+01:00""#, #"xap:MetadataDate="\#(whenText)""#),
        ])
        #expect(string(after) == expected)
    }

    @Test func `no XMP namespace: declaration and both properties are added to the Description`() throws {
        let (before, after) = try update("no-rating.xmp", to: 4)
        let expected = replacing(before, [(
            #"crs:Exposure2012="-0.50"/>"#,
            #"crs:Exposure2012="-0.50"\#n    xmlns:xmp="http://ns.adobe.com/xap/1.0/"\#n    xmp:Rating="4""#
                + #"\#n    xmp:MetadataDate="\#(whenText)"/>"#,
        )])
        #expect(string(after) == expected)
        #expect(try XMPSidecarReader.read(after).rating == XMPRating(4))
    }

    @Test func `byte-order mark is kept`() throws {
        let (_, after) = try update("utf8-bom.xmp", to: 2)
        #expect(after.starts(with: Data([0xEF, 0xBB, 0xBF])))
        #expect(try XMPSidecarReader.read(after).rating == XMPRating(2))
    }

    @Test func `the Windows rating is left as it is`() throws {
        let (_, after) = try update("microsoft-photo-rating.xmp", to: 5)
        #expect(try XMPSidecarReader.read(after).microsoftPhotoRating == "50")
    }

    @Test func `reject is written as -1`() throws {
        let (_, after) = try update("rating-attribute.xmp", to: -1)
        #expect(string(after).contains(#"xmp:Rating="-1""#))
    }

    @Test(arguments: ["rating-duplicated.xmp", "rating-resource-form.xmp"])
    func `unsupported forms are refused`(name: String) throws {
        #expect {
            _ = try update(name, to: 3)
        } throws: { error in
            if case XMPExchangeError.unsupportedXMPForm = error {
                true
            } else {
                false
            }
        }
    }

    @Test func `patching twice changes only the values again`() throws {
        let (_, first) = try update("rating-attribute.xmp", to: 5)
        let later = Date(timeInterval: 3600, since: when)
        let second = try XMPSidecarPatcher.updatedSidecar(
            from: first,
            rating: #require(XMPRating(2)),
            metadataDate: later,
            timeZone: oslo,
        )
        let expected = replacing(first, [
            (#"xmp:Rating="5""#, #"xmp:Rating="2""#),
            (whenText, "2026-12-04T11:12:03+01:00"),
        ])
        #expect(string(second) == expected)
    }

    @Test func `a comment mentioning the rating is ignored`() throws {
        let data = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <!-- old: xmp:Rating="1" -->
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="3"/>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(4)),
            metadataDate: when,
            timeZone: oslo,
        )
        #expect(string(after).contains(#"old: xmp:Rating="1""#))
        #expect(try XMPSidecarReader.read(after).rating == XMPRating(4))
    }

    @Test func `declared prefix on the root element is used without a new declaration`() throws {
        let data = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/" xmlns:xmp="http://ns.adobe.com/xap/1.0/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""/>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(3)),
            metadataDate: when,
            timeZone: oslo,
        )
        #expect(string(after).components(separatedBy: "xmlns:xmp").count == 2)
        #expect(string(after).contains(#"<rdf:Description rdf:about="" xmp:Rating="3" xmp:MetadataDate="#))
    }

    @Test func `a prefix taken by another namespace is not reused`() throws {
        let data = Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="urn:example:other" xmp:Rating="9"/>
         </rdf:RDF>
        </x:xmpmeta>
        """.utf8)
        let after = try XMPSidecarPatcher.updatedSidecar(
            from: data,
            rating: #require(XMPRating(3)),
            metadataDate: when,
            timeZone: oslo,
        )
        #expect(string(after).contains(#"xmlns:xmp1="http://ns.adobe.com/xap/1.0/" xmp1:Rating="3""#))
        #expect(string(after).contains(#"xmp:Rating="9""#))
    }
}

@Suite("New sidecars")
struct NewSidecarTests {
    @Test func `minimal sidecar without packet wrapper reads back`() throws {
        let data = try XMPSidecarPatcher.updatedSidecar(
            from: nil,
            rating: #require(XMPRating(1)),
            metadataDate: when,
            timeZone: oslo,
        )
        let text = string(data)
        #expect(!text.contains("xpacket"))
        #expect(text.hasPrefix("<x:xmpmeta"))
        #expect(text.contains(XMPSidecarPatcher.toolkitName))
        let snapshot = try XMPSidecarReader.read(data)
        #expect(snapshot.rating == XMPRating(1))
        #expect(snapshot.metadataDate == whenText)
        #expect(snapshot.formIssue == nil)
    }
}

@Suite("Verification")
struct SidecarVerifierTests {
    @Test func `a changed unrelated property fails verification`() throws {
        let original = try fixture("rating-attribute.xmp")
        let tampered = Data(replacing(original, [
            (#"xmp:Rating="3""#, #"xmp:Rating="4" xmp:MetadataDate="\#(whenText)""#),
            ("+0.35", "+0.40"),
        ]).utf8)
        #expect(throws: XMPExchangeError.self) {
            try XMPSidecarVerifier.verify(tampered, original: original, rating: #require(XMPRating(4)), metadataDate: whenText)
        }
    }

    @Test func `a wrong rating fails verification`() throws {
        let data = XMPSidecarPatcher.newSidecar(ratingText: "2", dateText: whenText)
        #expect(throws: XMPExchangeError.verificationFailed("rating reads back as 2")) {
            try XMPSidecarVerifier.verify(data, original: nil, rating: #require(XMPRating(3)), metadataDate: whenText)
        }
    }
}
