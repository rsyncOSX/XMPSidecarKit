import Foundation

/// Produces the bytes of a sidecar with a new rating, ready to be written.
///
/// An existing sidecar is changed by replacing or inserting only the
/// `xmp:Rating` and `xmp:MetadataDate` text, so every other byte stays the
/// same. A missing sidecar gets a minimal new one. Every result is verified by
/// reading it back before it is returned; nothing here touches the disk.
enum XMPSidecarPatcher {
    static let toolkitName = "XMPSidecarKit 1.0.0"

    /// The sidecar bytes to write: `existing` patched, or a new sidecar when
    /// `existing` is nil. Throws `unsupportedXMPForm` for a file the patch
    /// does not change, and `verificationFailed` if the result does not read
    /// back as expected.
    static func updatedSidecar(
        from existing: Data?,
        rating: XMPRating,
        metadataDate: Date,
        timeZone: TimeZone = .current,
    ) throws -> Data {
        let dateText = XMPDate.string(from: metadataDate, timeZone: timeZone)
        let result: Data = if let existing {
            try patch(existing, ratingText: rating.xmpText, dateText: dateText)
        } else {
            newSidecar(ratingText: rating.xmpText, dateText: dateText)
        }
        try XMPSidecarVerifier.verify(result, original: existing, rating: rating, metadataDate: dateText)
        return result
    }

    // MARK: - Patch

    static func patch(_ data: Data, ratingText: String, dateText: String) throws -> Data {
        let layout = try XMPTextLayout(data)
        var edits: [(range: NSRange, text: String)] = []

        switch (layout.rating, layout.metadataDate) {
        case let (rating?, date?):
            edits.append((rating.valueRange, ratingText))
            edits.append((date.valueRange, dateText))

        case let (rating?, nil):
            edits.append((rating.valueRange, ratingText))
            edits.append((NSRange(location: NSMaxRange(rating.fullRange), length: 0),
                          neighbour(of: rating, name: XMPNamespace.metadataDate, value: dateText)))

        case let (nil, date):
            if let date {
                edits.append((date.valueRange, dateText))
            }
            let target = try layout.descriptionTarget()
            var inserted = ""
            if let declaration = target.declaration {
                inserted += target.separator + declaration
            }
            inserted += target.separator + "\(target.prefix):\(XMPNamespace.rating)=\"\(ratingText)\""
            if date == nil {
                inserted += target.separator + "\(target.prefix):\(XMPNamespace.metadataDate)=\"\(dateText)\""
            }
            edits.append((NSRange(location: target.insertionPoint, length: 0), inserted))
        }

        let text = NSMutableString(string: layout.text)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            text.replaceCharacters(in: edit.range, with: edit.text)
        }
        var result = layout.hasByteOrderMark ? Data([0xEF, 0xBB, 0xBF]) : Data()
        result.append(Data((text as String).utf8))
        return result
    }

    /// A property written in the same form, prefix and layout as `occurrence`,
    /// for inserting right after it.
    private static func neighbour(of occurrence: XMPTextLayout.Occurrence, name: String, value: String) -> String {
        let qualified = "\(occurrence.prefix):\(name)"
        return switch occurrence.form {
        case .attribute: occurrence.separator + "\(qualified)=\"\(value)\""
        case .element: occurrence.separator + "<\(qualified)>\(value)</\(qualified)>"
        }
    }

    // MARK: - New sidecar

    /// A minimal sidecar: no packet wrapper and no padding, like Camera Raw sidecars.
    static func newSidecar(ratingText: String, dateText: String) -> Data {
        Data("""
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="\(toolkitName)">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="\(XMPNamespace.xmp)"
            xmp:Rating="\(ratingText)"
            xmp:MetadataDate="\(dateText)"/>
         </rdf:RDF>
        </x:xmpmeta>

        """.utf8)
    }
}

enum XMPSidecarVerifier {
    /// Checks that `patched` reads back with the expected rating and date, can
    /// be patched again, and, when there was an original, that every other
    /// property is unchanged.
    static func verify(_ patched: Data, original: Data?, rating: XMPRating, metadataDate: String) throws {
        let snapshot: XMPSidecarSnapshot
        do {
            snapshot = try XMPSidecarReader.read(patched)
        } catch {
            throw XMPExchangeError.verificationFailed("the result does not parse")
        }
        guard snapshot.rating == rating else {
            let found = snapshot.unsupportedRatingText ?? snapshot.rating?.xmpText ?? "missing"
            throw XMPExchangeError.verificationFailed("rating reads back as \(found)")
        }
        guard snapshot.metadataDate == metadataDate else {
            throw XMPExchangeError.verificationFailed("metadata date reads back as \(snapshot.metadataDate ?? "missing")")
        }
        if let issue = snapshot.formIssue {
            throw XMPExchangeError.verificationFailed(issue)
        }
        guard let original else { return }

        let before = try otherProperties(original)
        let after = try otherProperties(patched)
        guard before == after else {
            let changed = before.symmetricDifference(after).map(\.path).sorted()
            throw XMPExchangeError.verificationFailed("other properties changed: \(changed.joined(separator: ", "))")
        }
    }

    private static func otherProperties(_ data: Data) throws -> Set<XMPProperty> {
        try Set(XMPSidecarReader.properties(of: data).filter { property in
            !(property.namespace == XMPNamespace.xmp && property.isTopLevel
                && (property.name == XMPNamespace.rating || property.name == XMPNamespace.metadataDate))
        })
    }
}
