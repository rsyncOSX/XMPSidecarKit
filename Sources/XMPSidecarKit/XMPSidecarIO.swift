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

/// What planning needs from one existing sidecar.
struct XMPSidecarSnapshot: Hashable, Sendable {
    /// The sidecar's bytes, kept so a write can patch them and the stale
    /// check can compare digests.
    let data: Data
    let digest: String
    /// Parsed `xmp:Rating`; nil when absent.
    let rating: XMPRating?
    /// The raw text when `xmp:Rating` is present but not a RawCull value.
    let unsupportedRatingText: String?
    /// The raw text of `MicrosoftPhoto:Rating`, when present.
    let microsoftPhotoRating: String?
}

/// Reads a sidecar with ImageIO (`CGImageMetadataCreateFromXMPData`), which
/// is namespace-aware and accepts the attribute and element forms and the
/// packet wrapper.
///
/// Scaffold: implementation order step 1.
enum XMPSidecarReader {
    static func read(_: Data) throws -> XMPSidecarSnapshot {
        throw XMPExchangeError.notImplemented("XMPSidecarReader.read")
    }
}

/// Changes `xmp:Rating` and `xmp:MetadataDate` by replacing only their value
/// text in the original bytes, so everything else stays byte-identical.
///
/// - Finds the prefix the file binds to `XMPNamespace.xmp`.
/// - Adds the attribute to the `rdf:Description` that declares the namespace,
///   or adds the declaration to the first `rdf:Description`.
/// - Throws `unsupportedXMPForm` for a duplicated rating or a form it does not
///   handle; it never falls back to re-serializing.
/// - The caller verifies the result by reading it back before swapping it in.
///
/// Scaffold: implementation order step 1.
enum XMPSidecarPatcher {
    static func patch(_: Data, rating _: XMPRating, metadataDate _: Date) throws -> Data {
        throw XMPExchangeError.notImplemented("XMPSidecarPatcher.patch")
    }

    /// A new sidecar: `x:xmpmeta` with an `x:xmptk` naming this package, one
    /// `rdf:Description` with the rating and metadata date, no packet wrapper
    /// and no padding.
    static func newSidecar(rating _: XMPRating, metadataDate _: Date) throws -> Data {
        throw XMPExchangeError.notImplemented("XMPSidecarPatcher.newSidecar")
    }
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
