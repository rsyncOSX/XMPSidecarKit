import Foundation

/// Namespaces and property names the package reads or writes. Properties are
/// identified by namespace URI and name, never by prefix: older Adobe files
/// bind the XMP namespace to `xap:`, and any tool may choose another prefix.
public enum XMPNamespace {
    /// XMP basic. Holds `Rating` and `MetadataDate`.
    public static let xmp = "http://ns.adobe.com/xap/1.0/"
    /// Windows photo metadata. Holds a 0–99 `Rating` some tools write.
    public static let microsoftPhoto = "http://ns.microsoft.com/photo/1.0/"

    public static let rating = "Rating"
    public static let metadataDate = "MetadataDate"
}

enum XMPDate {
    /// ISO 8601 with seconds and time-zone offset, as XMP dates are written,
    /// for example `2026-12-04T10:12:03+01:00`, or `Z` for UTC.
    static func string(from date: Date, timeZone: TimeZone = .current) -> String {
        let style = Date.ISO8601FormatStyle(timeZone: timeZone)
            .year().month().day()
            .dateSeparator(.dash)
            .time(includingFractionalSeconds: false)
            .timeSeparator(.colon)
            .timeZone(separator: .colon)
        return date.formatted(style)
    }
}
