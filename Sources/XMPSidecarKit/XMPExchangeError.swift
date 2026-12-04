import Foundation

public enum XMPExchangeError: Error, Hashable, Sendable {
    case unreadableSidecar(String)
    case malformedXMP(String)
    /// The rating is duplicated or stored in a form the text patch does not
    /// change, such as `rdf:parseType="Resource"`. The file is left untouched.
    case unsupportedXMPForm(String)
    /// A patched sidecar did not read back as expected; nothing was written.
    case verificationFailed(String)
    /// The sidecar changed between planning and applying. Plan again.
    case staleSidecar
    case writeFailed(String)
    /// A plan entry names no sidecar, or a name that is not an `.xmp` file
    /// in the folder. Plans are public values; this guards forged ones.
    case invalidSidecarName(String)
    case stateStoreFailed(String)
}

extension XMPExchangeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unreadableSidecar(message): "The sidecar could not be read: \(message)"
        case let .malformedXMP(message): "The sidecar is not valid XMP: \(message)"
        case let .unsupportedXMPForm(message): "The sidecar stores the rating in a form RawCull does not change: \(message)"
        case let .verificationFailed(message): "The changed sidecar did not verify: \(message)"
        case .staleSidecar: "The sidecar changed after the preview was made."
        case let .writeFailed(message): "The sidecar could not be written: \(message)"
        case let .invalidSidecarName(name): "\"\(name)\" is not a sidecar name in the folder."
        case let .stateStoreFailed(message): "The exchange state could not be saved: \(message)"
        }
    }
}
