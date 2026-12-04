import Foundation

/// An XMP rating as editors write it in `xmp:Rating`:
/// `-1` reject, `0` unrated, `1...5` stars.
///
/// The package works only in these values. Host-specific meanings, such as a
/// "keeper" state, are translated by the host before and after an exchange.
public struct XMPRating: Hashable, Sendable, Codable {
    public static let validRange = -1 ... 5

    public static let reject = XMPRating(uncheckedValue: -1)
    public static let unrated = XMPRating(uncheckedValue: 0)

    public let value: Int

    /// Returns nil when `value` is outside `-1...5`.
    public init?(_ value: Int) {
        guard Self.validRange.contains(value) else { return nil }
        self.value = value
    }

    /// Parses the text form found in a sidecar. Editors may write decimals
    /// such as `"3.0"`; only whole numbers in range are accepted.
    public init?(xmpText: String) {
        let trimmed = xmpText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let integer = Int(trimmed) {
            self.init(integer)
        } else if let double = Double(trimmed), double.rounded() == double, let integer = Int(exactly: double) {
            self.init(integer)
        } else {
            return nil
        }
    }

    private init(uncheckedValue: Int) {
        value = uncheckedValue
    }

    public static func stars(_ count: Int) -> XMPRating? {
        guard (1 ... 5).contains(count) else { return nil }
        return XMPRating(count)
    }

    public var isReject: Bool {
        value == -1
    }

    public var isUnrated: Bool {
        value == 0
    }

    /// The text written to `xmp:Rating`.
    public var xmpText: String {
        String(value)
    }
}

extension XMPRating: CustomStringConvertible {
    public var description: String {
        switch value {
        case -1: "reject"
        case 0: "unrated"
        default: "\(value)★"
        }
    }
}
