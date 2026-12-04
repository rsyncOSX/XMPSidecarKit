import Foundation

/// Where the rating and metadata date sit in a sidecar's text, found without
/// re-serializing anything. The patcher replaces or inserts text at these
/// positions so every other byte stays the same.
///
/// The scan is deliberately narrow. It handles a rating written as an
/// attribute (`xmp:Rating="3"`) or as a simple element
/// (`<xmp:Rating>3</xmp:Rating>`), under whatever prefix the file binds to the
/// XMP namespace. Anything else throws `unsupportedXMPForm`, and the file is
/// left alone.
struct XMPTextLayout {
    enum Form: Equatable {
        case attribute
        case element
    }

    struct Occurrence: Equatable {
        let form: Form
        /// The value text, without surrounding whitespace (UTF-16 offsets).
        let valueRange: NSRange
        /// The whole attribute (`xmp:Rating="3"`) or element, for insertions
        /// placed beside it.
        let fullRange: NSRange
        /// Whitespace before the attribute, or the indentation before the
        /// element's line, reused for a neighbouring insertion.
        let separator: String
        let prefix: String
    }

    static let rdfNamespace = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"

    /// The text after an optional UTF-8 byte-order mark.
    let text: NSString
    let hasByteOrderMark: Bool
    /// Prefixes the file binds to the XMP namespace, in order of appearance.
    let xmpPrefixes: [String]
    let rating: Occurrence?
    let metadataDate: Occurrence?

    init(_ data: Data) throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        hasByteOrderMark = data.starts(with: bom)
        let body = hasByteOrderMark ? data.dropFirst(bom.count) : data[...]
        guard let string = String(data: Data(body), encoding: .utf8) else {
            throw XMPExchangeError.unsupportedXMPForm("the sidecar is not UTF-8")
        }
        text = string as NSString
        let comments = Self.commentRanges(in: text)

        if Self.firstMatch(#"xmlns\s*=\s*(["'])\#(Self.escaped(XMPNamespace.xmp))\1"#, in: text, outside: comments) != nil {
            throw XMPExchangeError.unsupportedXMPForm("the XMP namespace is the default namespace")
        }
        xmpPrefixes = Self.prefixes(boundTo: XMPNamespace.xmp, in: text, outside: comments)

        rating = try Self.single(XMPNamespace.rating, prefixes: xmpPrefixes, in: text, outside: comments)
        metadataDate = try Self.single(XMPNamespace.metadataDate, prefixes: xmpPrefixes, in: text, outside: comments)
    }

    // MARK: - Finding properties

    private static func single(
        _ name: String,
        prefixes: [String],
        in text: NSString,
        outside comments: [NSRange],
    ) throws -> Occurrence? {
        var found: [Occurrence] = []
        for prefix in prefixes {
            found += attributes(name, prefix: prefix, in: text, outside: comments)
            found += try elements(name, prefix: prefix, in: text, outside: comments)
        }
        // The same prefix can be declared on several elements; one property
        // is found once per position.
        var seen = Set<Int>()
        found = found.filter { seen.insert($0.fullRange.location).inserted }
        guard found.count <= 1 else {
            throw XMPExchangeError.unsupportedXMPForm("xmp:\(name) appears \(found.count) times")
        }
        return found.first
    }

    private static func attributes(
        _ name: String,
        prefix: String,
        in text: NSString,
        outside comments: [NSRange],
    ) -> [Occurrence] {
        let pattern = #"(\s+)(\#(escaped(prefix)):\#(name)\s*=\s*(["'])([^"']*)\3)"#
        return matches(pattern, in: text, outside: comments).map { match in
            let quoted = match.range(at: 4)
            return Occurrence(
                form: .attribute,
                valueRange: trimmed(quoted, in: text),
                fullRange: match.range(at: 2),
                separator: text.substring(with: match.range(at: 1)),
                prefix: prefix,
            )
        }
    }

    private static func elements(
        _ name: String,
        prefix: String,
        in text: NSString,
        outside comments: [NSRange],
    ) throws -> [Occurrence] {
        let qualified = escaped(prefix) + ":" + name
        let open = #"<\#(qualified)((?:\s[^>]*?)?)(/?)>"#
        return try matches(open, in: text, outside: comments).map { match in
            let attributes = text.substring(with: match.range(at: 1))
            if match.range(at: 2).length > 0 {
                throw XMPExchangeError.unsupportedXMPForm("\(prefix):\(name) is an empty element")
            }
            if attributes.contains("parseType") || attributes.contains("resource") {
                throw XMPExchangeError.unsupportedXMPForm("\(prefix):\(name) is a nested resource")
            }
            let afterOpen = NSMaxRange(match.range)
            let closeSearch = NSRange(location: afterOpen, length: text.length - afterOpen)
            let close = try NSRegularExpression(pattern: #"</\#(qualified)\s*>"#)
            guard let closing = close.firstMatch(in: text as String, range: closeSearch) else {
                throw XMPExchangeError.unsupportedXMPForm("\(prefix):\(name) is not closed")
            }
            let content = NSRange(location: afterOpen, length: closing.range.location - afterOpen)
            if text.substring(with: content).contains("<") {
                throw XMPExchangeError.unsupportedXMPForm("\(prefix):\(name) has nested elements")
            }
            let full = NSRange(location: match.range.location, length: NSMaxRange(closing.range) - match.range.location)
            return Occurrence(
                form: .element,
                valueRange: trimmed(content, in: text),
                fullRange: full,
                separator: lineIndentation(before: match.range.location, in: text),
                prefix: prefix,
            )
        }
    }

    // MARK: - Finding where to insert

    /// The `rdf:Description` start tag to add the rating to, and the prefix to
    /// use. When no XMP prefix is in scope, `declaration` holds the namespace
    /// declaration to add with it.
    struct DescriptionTarget {
        /// Where new attributes go: after the last attribute, before `>` or `/>`.
        let insertionPoint: Int
        /// Whitespace placed before each inserted attribute.
        let separator: String
        let prefix: String
        let declaration: String?
    }

    func descriptionTarget() throws -> DescriptionTarget {
        let comments = Self.commentRanges(in: text)
        let rdfPrefixes = Self.prefixes(boundTo: Self.rdfNamespace, in: text, outside: comments)
        var tags: [NSRange] = []
        for prefix in rdfPrefixes {
            for match in Self.matches(#"<\#(Self.escaped(prefix)):Description(?=[\s/>])"#, in: text, outside: comments) {
                if let tag = Self.startTag(at: match.range.location, in: text) {
                    tags.append(tag)
                }
            }
        }
        tags.sort { $0.location < $1.location }
        guard let first = tags.first else {
            throw XMPExchangeError.unsupportedXMPForm("no rdf:Description to add the rating to")
        }

        // A Description that declares the XMP namespace itself.
        for tag in tags {
            let content = text.substring(with: tag)
            if let prefix = xmpPrefixes.first(where: { Self.declares($0, in: content as NSString) }) {
                return target(in: tag, prefix: prefix, declaration: nil)
            }
        }
        // A declaration before the first Description is on an ancestor
        // (x:xmpmeta or rdf:RDF) and is in scope for every Description.
        let ancestorPrefix = xmpPrefixes.first { prefix in
            Self.declares(prefix, in: text.substring(to: first.location) as NSString, outside: comments)
        }
        if let ancestorPrefix {
            return target(in: first, prefix: ancestorPrefix, declaration: nil)
        }
        // None in scope: declare one. Avoid a prefix the file uses for something else.
        var prefix = "xmp"
        var counter = 1
        func isDeclared(_ candidate: String) -> Bool {
            Self.firstMatch(#"xmlns:\#(Self.escaped(candidate))\s*="#, in: text, outside: []) != nil
        }
        while isDeclared(prefix) {
            prefix = "xmp\(counter)"
            counter += 1
        }
        return target(in: first, prefix: prefix, declaration: "xmlns:\(prefix)=\"\(XMPNamespace.xmp)\"")
    }

    private func target(in tag: NSRange, prefix: String, declaration: String?) -> DescriptionTarget {
        // Back over `>`, `/` and whitespace to just after the last attribute.
        var end = NSMaxRange(tag) - 1 // the '>'
        if end > tag.location, text.character(at: end - 1) == UInt16(UInt8(ascii: "/")) {
            end -= 1
        }
        while end > tag.location, Self.isWhitespace(text.character(at: end - 1)) {
            end -= 1
        }
        // Search UTF-16 units: in Swift a CRLF pair is one Character, so a
        // Character search for "\n" never finds it.
        let tagText = text.substring(with: tag) as NSString
        let separator: String
        let lastBreak = tagText.range(of: "\n", options: .backwards)
        if lastBreak.location != NSNotFound {
            let rest = tagText.substring(from: NSMaxRange(lastBreak))
            let indentation = rest.prefix { $0 == " " || $0 == "\t" }
            separator = Self.lineBreak(endingAt: tag.location + lastBreak.location, in: text) + indentation
        } else {
            separator = " "
        }
        return DescriptionTarget(insertionPoint: end, separator: separator, prefix: prefix, declaration: declaration)
    }

    // MARK: - Helpers

    static func escaped(_ string: String) -> String {
        NSRegularExpression.escapedPattern(for: string)
    }

    private static func prefixes(boundTo namespace: String, in text: NSString, outside comments: [NSRange]) -> [String] {
        let pattern = #"xmlns:([A-Za-z_][A-Za-z0-9_.\-]*)\s*=\s*(["'])\#(escaped(namespace))\2"#
        var result: [String] = []
        for match in matches(pattern, in: text, outside: comments) {
            let prefix = text.substring(with: match.range(at: 1))
            if !result.contains(prefix) {
                result.append(prefix)
            }
        }
        return result
    }

    private static func matches(_ pattern: String, in text: NSString, outside comments: [NSRange]) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length)).filter { match in
            !comments.contains { NSLocationInRange(match.range.location, $0) }
        }
    }

    private static func firstMatch(_ pattern: String, in text: NSString, outside comments: [NSRange]) -> NSTextCheckingResult? {
        matches(pattern, in: text, outside: comments).first
    }

    private static func commentRanges(in text: NSString) -> [NSRange] {
        guard let regex = try? NSRegularExpression(pattern: "<!--.*?-->", options: [.dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map(\.range)
    }

    /// The start tag beginning at `location`, ending at the first `>` outside quotes.
    private static func startTag(at location: Int, in text: NSString) -> NSRange? {
        var quote: UInt16?
        var index = location
        while index < text.length {
            let character = text.character(at: index)
            if let open = quote {
                if character == open {
                    quote = nil
                }
            } else if character == UInt16(UInt8(ascii: "\"")) || character == UInt16(UInt8(ascii: "'")) {
                quote = character
            } else if character == UInt16(UInt8(ascii: ">")) {
                return NSRange(location: location, length: index - location + 1)
            }
            index += 1
        }
        return nil
    }

    private static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, isWhitespace(text.character(at: start)) {
            start += 1
        }
        while end > start, isWhitespace(text.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }

    /// `"\n" + indentation` when only whitespace precedes `location` on its
    /// line, otherwise a single space.
    private static func lineIndentation(before location: Int, in text: NSString) -> String {
        var index = location
        while index > 0 {
            let character = text.character(at: index - 1)
            if character == UInt16(UInt8(ascii: "\n")) {
                return lineBreak(endingAt: index - 1, in: text)
                    + text.substring(with: NSRange(location: index, length: location - index))
            }
            guard character == UInt16(UInt8(ascii: " ")) || character == UInt16(UInt8(ascii: "\t")) else { return " " }
            index -= 1
        }
        return " "
    }

    /// `"\r\n"` or `"\n"`, matching the line break whose `\n` is at `location`.
    private static func lineBreak(endingAt location: Int, in text: NSString) -> String {
        location > 0 && text.character(at: location - 1) == 0x0D ? "\r\n" : "\n"
    }

    /// Whether `content` declares `prefix` itself (`xmlns:xmp=`), not a
    /// longer prefix that starts the same way (`xmlns:xmpMM=`).
    private static func declares(_ prefix: String, in content: NSString, outside comments: [NSRange] = []) -> Bool {
        firstMatch(#"xmlns:\#(escaped(prefix))\s*="#, in: content, outside: comments) != nil
    }

    private static func isWhitespace(_ character: UInt16) -> Bool {
        character == 0x20 || character == 0x09 || character == 0x0A || character == 0x0D
    }
}
