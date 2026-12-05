import Foundation
import ImageIO

/// What planning needs from one existing sidecar.
struct XMPSidecarSnapshot: Hashable, Sendable {
    /// The sidecar's bytes, kept so a write can patch them and the stale
    /// check can compare digests.
    let data: Data
    let digest: String
    /// Parsed `xmp:Rating`; nil when absent or not a RawCull value.
    let rating: XMPRating?
    /// The raw text when `xmp:Rating` is present but not a whole number in -1...5.
    let unsupportedRatingText: String?
    /// The raw text of `xmp:MetadataDate`, when present.
    let metadataDate: String?
    /// The raw text of `MicrosoftPhoto:Rating`, when present.
    let microsoftPhotoRating: String?
    /// Why the text patch cannot change this file, if it cannot. ImageIO
    /// flattens some forms (a duplicated rating, `rdf:parseType="Resource"`),
    /// so this comes from the patcher's own scan.
    let formIssue: String?
}

/// One property as ImageIO reports it.
struct XMPProperty: Hashable, Sendable {
    let namespace: String
    /// ImageIO's path, for example `xmp:Rating` or `dc:subject[0]`. Prefixes
    /// in paths are ImageIO's own, so they are stable for one file.
    let path: String
    /// The string value for simple properties; `<array>` and similar markers
    /// for containers, whose items are reported separately.
    let value: String

    var isTopLevel: Bool {
        !path.contains("/") && !path.contains("[")
    }

    var name: String {
        path.split(separator: ":", maxSplits: 1).last.map(String.init) ?? path
    }
}

/// Reads a sidecar with ImageIO (`CGImageMetadataCreateFromXMPData`), which
/// is namespace-aware: a file that binds the XMP namespace to `xap:` reads
/// the same as one that uses `xmp:`. It accepts the attribute and element
/// forms, the packet wrapper and a UTF-8 byte-order mark.
enum XMPSidecarReader {
    /// ImageIO adds `iio:hasXMP`; it is not in the file.
    static let imageIONamespace = "http://ns.apple.com/ImageIO/1.0/"

    static func read(_ data: Data) throws -> XMPSidecarSnapshot {
        let properties = try properties(of: data)

        func topLevel(_ namespace: String, _ name: String) -> String? {
            properties.first { $0.namespace == namespace && $0.isTopLevel && $0.name == name }?.value
        }

        let ratingText = topLevel(XMPNamespace.xmp, XMPNamespace.rating)
        let rating = ratingText.flatMap(XMPRating.init(xmpText:))

        let formIssue: String?
        do {
            _ = try XMPTextLayout(data)
            formIssue = nil
        } catch let XMPExchangeError.unsupportedXMPForm(message) {
            formIssue = message
        }

        return XMPSidecarSnapshot(
            data: data,
            digest: SidecarDigest.sha256(data),
            rating: rating,
            unsupportedRatingText: rating == nil ? ratingText : nil,
            metadataDate: topLevel(XMPNamespace.xmp, XMPNamespace.metadataDate),
            microsoftPhotoRating: topLevel(XMPNamespace.microsoftPhoto, XMPNamespace.rating),
            formIssue: formIssue,
        )
    }

    /// Every property in the sidecar, recursively, without ImageIO's own tags.
    static func properties(of data: Data) throws -> [XMPProperty] {
        // ImageIO is lenient: a sidecar cut off inside rdf:Description still
        // parses, with the properties after the cut missing. A missing rating
        // would then import as "unrated", so the XML must be complete first.
        let structure = XMLStructure(data)
        if let problem = structure.problem {
            throw XMPExchangeError.malformedXMP(problem)
        }
        guard let metadata = CGImageMetadataCreateFromXMPData(data as CFData)
            ?? doubleQuotedNamespaces(data).flatMap({ CGImageMetadataCreateFromXMPData($0 as CFData) })
        else {
            // ImageIO also returns nil for well-formed XMP with no properties,
            // such as an empty rdf:Description. That is an empty sidecar, not
            // a broken one.
            if structure.hasRDF {
                return []
            }
            throw XMPExchangeError.malformedXMP("ImageIO could not parse the sidecar")
        }
        var result: [XMPProperty] = []
        let options = [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, options) { path, tag in
            let namespace = CGImageMetadataTagCopyNamespace(tag) as String? ?? ""
            guard namespace != imageIONamespace else { return true }
            result.append(XMPProperty(namespace: namespace, path: path as String, value: describe(tag)))
            return true
        }
        return result
    }

    /// ImageIO returns `nil` when a namespace is declared in single quotes
    /// (`xmlns:xmp='…'`), which is how ExifTool writes every sidecar. This
    /// copy, used only for reading, puts those declarations in double quotes.
    /// It returns `nil` when there is nothing to change.
    static func doubleQuotedNamespaces(_ data: Data) -> Data? {
        let pattern = #"(xmlns(?::[A-Za-z_][A-Za-z0-9_.\-]*)?\s*=\s*)'([^'"]*)'"#
        guard let text = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: pattern)
        else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard regex.firstMatch(in: text, range: range) != nil else { return nil }
        let quoted = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1\"$2\"")
        // String(data:) keeps a byte-order mark as U+FEFF, so it survives.
        return Data(quoted.utf8)
    }

    /// The result of a strict XML parse of the sidecar.
    struct XMLStructure {
        /// Why the bytes are not a complete, well-formed XML document; nil when they are.
        let problem: String?
        /// The document has an `rdf:RDF` element in the RDF namespace.
        let hasRDF: Bool

        init(_ data: Data) {
            final class Finder: NSObject, XMLParserDelegate {
                var foundRDF = false

                func parser(
                    _: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName _: String?,
                    attributes _: [String: String] = [:],
                ) {
                    if elementName == "RDF", namespaceURI == XMPTextLayout.rdfNamespace {
                        foundRDF = true
                    }
                }
            }
            guard !data.isEmpty else {
                problem = "the file is empty"
                hasRDF = false
                return
            }
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            let finder = Finder()
            parser.delegate = finder
            if parser.parse() {
                problem = nil
            } else {
                // XMLParser's own messages are not meant for people; the line
                // is what helps.
                problem = "the XML is incomplete or not well-formed (line \(parser.lineNumber))"
            }
            hasRDF = finder.foundRDF
        }
    }

    private static func describe(_ tag: CGImageMetadataTag) -> String {
        switch CGImageMetadataTagGetType(tag) {
        case .string:
            (CGImageMetadataTagCopyValue(tag) as? String) ?? ""
        case .arrayUnordered: "<bag>"
        case .arrayOrdered: "<seq>"
        case .alternateArray: "<alt>"
        case .alternateText: "<alt-text>"
        case .structure: "<struct>"
        default: "<other>"
        }
    }
}
