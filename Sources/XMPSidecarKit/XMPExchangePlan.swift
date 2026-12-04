import Foundation

/// One file the host wants to exchange, with its current app-side rating
/// already translated to XMP values. `nil` means the app has no rating: no
/// decision on a first exchange, a cleared rating after one (see
/// `XMPPlanEntry.Action.clearSidecarRating`).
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
    /// The sidecar's rating is not a whole number in `-1...5`, for example
    /// `"2.5"` (valid XMP, not a RawCull value) or `"7"`. It is never overwritten.
    case unsupportedRating(String)
    /// The format reads XMP embedded in the file (DNG, JPEG, ...); no sidecar.
    case embeddedXMPFormat
    /// Another original owns the same sidecar name, e.g. `_DSC1.JPG` when
    /// `_DSC1.ARW` owns `_DSC1.xmp`.
    case sidecarSharedWith(String)
    /// The rating is duplicated or stored in a form the text patch does not
    /// handle, such as `rdf:parseType="Resource"`. The file is left untouched.
    case unsupportedXMPForm
}

public struct XMPPlanEntry: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        /// Export: write a new minimal sidecar.
        case createSidecar
        /// Export: merge `xmp:Rating` into the existing sidecar.
        case updateSidecar
        /// Export: the app's rating was cleared after the last exchange, so
        /// the sidecar's rating is set to `0` (unrated). Only planned when a
        /// record shows the two sides last agreed on a rating; with no record,
        /// an unrated app value is `skipped(.noAppDecision)`.
        case clearSidecarRating
        /// Import: the value the host should apply. `nil` clears the app rating.
        case importRating(XMPRating?)
        case unchanged
        /// Both sides changed since the last exchange and disagree.
        case conflict
        case skipped(XMPSkipReason)
        case failed(XMPExchangeError)
    }

    /// Something in the sidecar the photographer should know about, shown in
    /// the preview without changing the action.
    public enum Notice: Hashable, Sendable {
        /// `MicrosoftPhoto:Rating` is present and will disagree after a change.
        case microsoftPhotoRatingPresent(String)
        /// The file name was given this many more times; only the first item
        /// (and its rating) was planned.
        case repeatedItemsIgnored(Int)
    }

    public var id: String {
        fileName
    }

    public let fileName: String
    /// The sidecar name on disk when it exists (any case), otherwise the name
    /// a new sidecar would get. Empty when the file gets no sidecar.
    public let sidecarName: String
    public let appRating: XMPRating?
    /// `nil` when there is no sidecar or it has no `xmp:Rating`.
    public let sidecarRating: XMPRating?
    public let action: Action
    /// SHA-256 of the sidecar bytes the plan was built from, used to detect a
    /// sidecar that changed between planning and applying. `nil` when absent.
    public let observedSidecarDigest: String?
    public let notices: [Notice]

    public init(
        fileName: String,
        sidecarName: String,
        appRating: XMPRating?,
        sidecarRating: XMPRating?,
        action: Action,
        observedSidecarDigest: String?,
        notices: [Notice] = [],
    ) {
        self.fileName = fileName
        self.sidecarName = sidecarName
        self.appRating = appRating
        self.sidecarRating = sidecarRating
        self.action = action
        self.observedSidecarDigest = observedSidecarDigest
        self.notices = notices
    }
}

extension XMPPlanEntry {
    func adding(_ notice: Notice) -> XMPPlanEntry {
        XMPPlanEntry(
            fileName: fileName,
            sidecarName: sidecarName,
            appRating: appRating,
            sidecarRating: sidecarRating,
            action: action,
            observedSidecarDigest: observedSidecarDigest,
            notices: notices + [notice],
        )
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
        /// The task was cancelled before this file was reached. Nothing was
        /// done to it; plan again to carry on.
        case cancelled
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

/// What `XMPExchangeEngine.apply` did.
public struct XMPApplyOutcome: Hashable, Sendable {
    /// One result per plan entry, in plan order. Store every `importValue`,
    /// even when `stateError` is set.
    public let results: [XMPApplyResult]
    /// Set when the files were handled but the exchange state could not be
    /// saved. Sidecars written before the failure are found in step by the
    /// next plan.
    public let stateError: XMPExchangeError?

    public init(results: [XMPApplyResult], stateError: XMPExchangeError? = nil) {
        self.results = results
        self.stateError = stateError
    }

    /// True when the task was cancelled before every file was handled. The
    /// files handled before that are in `results` as usual, and recorded.
    public var wasCancelled: Bool {
        results.contains { $0.outcome == .cancelled }
    }
}

/// How far `plan` or `apply` has come. Reported once per file, after it is
/// handled, on the engine's actor: hop to the main actor before touching UI.
public struct XMPExchangeProgress: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        /// Reading sidecars for a plan.
        case planning
        /// Writing sidecars or collecting import values.
        case applying
    }

    public let phase: Phase
    /// Files handled so far, including `fileName`.
    public let completed: Int
    public let total: Int
    /// The file just handled.
    public let fileName: String

    public init(phase: Phase, completed: Int, total: Int, fileName: String) {
        self.phase = phase
        self.completed = completed
        self.total = total
        self.fileName = fileName
    }

    /// `0...1`; `1` for an empty plan.
    public var fractionCompleted: Double {
        total == 0 ? 1 : Double(completed) / Double(total)
    }
}

/// Receives progress from `plan` and `apply`.
public typealias XMPProgressHandler = @Sendable (XMPExchangeProgress) -> Void
