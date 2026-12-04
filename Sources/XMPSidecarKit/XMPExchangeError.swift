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
        case let .stateStoreFailed(message): "The exchange state could not be saved: \(message)"
        }
    }
}

/// Thrown by `XMPExchangeEngine.apply` when the files were handled but the
/// exchange state could not be saved. `results` is what `apply` would have
/// returned; store its `importValue`s as usual.
public struct XMPStateSaveError: Error, Hashable, Sendable {
    public let results: [XMPApplyResult]
    public let error: XMPExchangeError

    public init(results: [XMPApplyResult], error: XMPExchangeError) {
        self.results = results
        self.error = error
    }
}

extension XMPStateSaveError: LocalizedError {
    public var errorDescription: String? {
        error.errorDescription
    }
}
