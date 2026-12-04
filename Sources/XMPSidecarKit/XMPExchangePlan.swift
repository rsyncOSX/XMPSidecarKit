import Foundation

/// One file the host wants to exchange, with its current app-side rating
/// already translated to XMP values. `nil` means the app has no decision.
public struct XMPExchangeItem: Hashable, Sendable {
    public let fileName: String
    public let appRating: XMPRating?

    public init(fileName: String, appRating: XMPRating?) {
        self.fileName = fileName
        self.appRating = appRating
    }
}

public enum XMPExchangeDirection: String, Sendable, Codable {
    case export
    case `import`
}

public enum XMPSkipReason: Hashable, Sendable {
    /// Export: the app has no decision for this file.
    case noAppDecision
    /// Import: the sidecar is missing or has no `xmp:Rating`.
    case noSidecarRating
    /// Export: the sidecar changed since the last exchange and the app did not.
    case sidecarNewer
    /// Import: the app changed since the last exchange and the sidecar did not.
    case appNewer
    /// The sidecar holds a rating outside `-1...5` or a non-numeric value.
    case invalidRating(String)
}

public struct XMPPlanEntry: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        /// Export: write a new minimal sidecar.
        case createSidecar
        /// Export: merge `xmp:Rating` into the existing sidecar.
        case updateSidecar
        /// Import: the value the host should apply. `nil` clears the app rating.
        case importRating(XMPRating?)
        case unchanged
        /// Both sides changed since the last exchange and disagree.
        case conflict
        case skipped(XMPSkipReason)
        case failed(XMPExchangeError)
    }

    public var id: String {
        fileName
    }

    public let fileName: String
    public let sidecarName: String
    public let appRating: XMPRating?
    /// `nil` when there is no sidecar or it has no `xmp:Rating`.
    public let sidecarRating: XMPRating?
    public let action: Action
    /// SHA-256 of the sidecar bytes the plan was built from, used to detect a
    /// sidecar that changed between planning and applying. `nil` when absent.
    public let observedSidecarDigest: String?

    public init(
        fileName: String,
        sidecarName: String,
        appRating: XMPRating?,
        sidecarRating: XMPRating?,
        action: Action,
        observedSidecarDigest: String?,
    ) {
        self.fileName = fileName
        self.sidecarName = sidecarName
        self.appRating = appRating
        self.sidecarRating = sidecarRating
        self.action = action
        self.observedSidecarDigest = observedSidecarDigest
    }
}

public struct XMPExchangePlan: Hashable, Sendable {
    public let folder: URL
    public let direction: XMPExchangeDirection
    public let naming: SidecarNaming
    public let entries: [XMPPlanEntry]

    public init(folder: URL, direction: XMPExchangeDirection, naming: SidecarNaming, entries: [XMPPlanEntry]) {
        self.folder = folder
        self.direction = direction
        self.naming = naming
        self.entries = entries
    }

    public var conflicts: [XMPPlanEntry] {
        entries.filter { $0.action == .conflict }
    }
}

public enum ConflictResolution: Hashable, Sendable {
    case keepApp
    case keepSidecar
    case skip
}

public struct XMPApplyResult: Identifiable, Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        /// Export: the sidecar was written.
        case written
        /// Import: the host should store this value, then call `recordImported`.
        case importValue(XMPRating?)
        case unchanged
        case skipped
        /// Retryable; never recorded as exchanged.
        case failed(XMPExchangeError)
    }

    public var id: String {
        fileName
    }

    public let fileName: String
    public let outcome: Outcome

    public init(fileName: String, outcome: Outcome) {
        self.fileName = fileName
        self.outcome = outcome
    }
}
