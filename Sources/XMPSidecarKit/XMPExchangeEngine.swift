import Foundation

/// Plans and applies rating exchanges between a host and XMP sidecars.
///
/// The host passes plain folder URLs it already has access to; the engine
/// never resolves security-scoped bookmarks.
///
/// Typical use: `planExport` or `planImport`, show the plan, collect conflict
/// resolutions, `apply`, and for imported values store them in the app and
/// then call `recordImported`.
public actor XMPExchangeEngine {
    public nonisolated let naming: SidecarNaming
    public nonisolated let formats: SidecarFormatPolicy
    private let store: any XMPExchangeStateStore
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone

    /// - Parameters:
    ///   - now: The time written to `xmp:MetadataDate`. Injected for tests.
    ///   - timeZone: The offset written with that time.
    public init(
        naming: SidecarNaming,
        formats: SidecarFormatPolicy = .proprietaryRAW,
        store: any XMPExchangeStateStore,
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: TimeZone = .current,
    ) {
        self.naming = naming
        self.formats = formats
        self.store = store
        self.now = now
        self.timeZone = timeZone
    }

    /// What an export would do with each file. Reads sidecars and the
    /// exchange state; writes nothing.
    ///
    /// Originals in an embedded-XMP format are planned as
    /// `skipped(.embeddedXMPFormat)`, and originals that share a sidecar name
    /// with another as `skipped(.sidecarSharedWith(owner))`
    /// (see `SidecarAssigner`). Entries keep the order of `items`. An item
    /// whose file name appeared earlier is left out, and the kept entry
    /// carries `Notice.repeatedItemsIgnored`.
    ///
    /// Throws `CancellationError` if the task is cancelled; nothing has been
    /// written, so nothing needs undoing. `progress` is called after each file.
    public func planExport(
        folder: URL,
        items: [XMPExchangeItem],
        progress: XMPProgressHandler? = nil,
    ) async throws -> XMPExchangePlan {
        try await plan(folder: folder, items: items, direction: .export, progress: progress)
    }

    /// What an import would do with each file. Reads sidecars and the
    /// exchange state; writes nothing. A sidecar that is a symbolic link to a
    /// regular file is read through the link; export refuses such links.
    /// Cancellation and progress work as for `planExport`.
    public func planImport(
        folder: URL,
        items: [XMPExchangeItem],
        progress: XMPProgressHandler? = nil,
    ) async throws -> XMPExchangePlan {
        try await plan(folder: folder, items: items, direction: .import, progress: progress)
    }

    private func plan(
        folder: URL,
        items: [XMPExchangeItem],
        direction: XMPExchangeDirection,
        progress: XMPProgressHandler?,
    ) async throws -> XMPExchangePlan {
        try Task.checkCancellation()
        let state = try await store.load(folder: folder)
        let planner = XMPExchangePlanner(folder: folder, naming: naming, formats: formats, state: state)
        return try planner.plan(items, direction: direction, progress: progress)
    }

    /// Carries out a plan.
    ///
    /// - Export: creates or patches sidecars, sets `xmp:MetadataDate`, verifies
    ///   each result by reading it back and swaps it in atomically. A sidecar
    ///   that changed since planning fails with `staleSidecar` and is left as
    ///   it is. Written and unchanged files are recorded.
    /// - Import: returns `importValue` for the host to store; nothing is
    ///   recorded until the host calls `recordImported(_:in:)`. Import never
    ///   writes sidecars.
    /// - Conflicts follow `resolutions`; a conflict without one is skipped.
    ///   `keepSidecar` returns `importValue` in either direction. `keepApp`
    ///   writes the app's rating on export (an unrated app value as `0`) and
    ///   is skipped on import.
    ///
    /// `apply` never throws. If the exchange state cannot be saved, the
    /// outcome carries the results and `stateError`; store the
    /// `importValue`s either way. Sidecars written before a failed save are
    /// found in step by the next plan.
    ///
    /// Cancelling the task stops `apply` between files, never inside one: a
    /// sidecar is either fully written or untouched. Files not reached are
    /// reported as `cancelled` (see `XMPApplyOutcome.wasCancelled`), and the
    /// files handled before are recorded as usual. `progress` is called after
    /// each file.
    public func apply(
        _ plan: XMPExchangePlan,
        resolutions: [String: ConflictResolution] = [:],
        progress: XMPProgressHandler? = nil,
    ) async -> XMPApplyOutcome {
        let applier = XMPExchangeApplier(
            plan: plan,
            resolutions: resolutions,
            metadataDate: now(),
            timeZone: timeZone,
            progress: progress,
        )
        let (results, records) = applier.run()
        guard !records.isEmpty else { return XMPApplyOutcome(results: results) }
        do {
            try await store.merge(records, folder: plan.folder)
            return XMPApplyOutcome(results: results)
        } catch {
            return XMPApplyOutcome(
                results: results,
                stateError: error as? XMPExchangeError ?? .stateStoreFailed(error.localizedDescription),
            )
        }
    }

    /// Records imported values once the host has stored them. Pass the results
    /// of `apply` (for either direction) whose `importValue` the host stored;
    /// other results are ignored.
    public func recordImported(_ results: [XMPApplyResult], in plan: XMPExchangePlan) async throws {
        let entries = Dictionary(plan.entries.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
        var records: [String: XMPExchangeRecord] = [:]
        for result in results {
            guard case let .importValue(rating) = result.outcome,
                  let digest = entries[result.fileName]?.observedSidecarDigest
            else { continue }
            records[result.fileName] = XMPExchangeRecord(
                rating: XMPExchangePlanner.normalised(rating),
                sidecarDigest: digest,
            )
        }
        guard !records.isEmpty else { return }
        try await store.merge(records, folder: plan.folder)
    }

    /// Names on disk of sidecars that exist for these files, for the copy file
    /// list. Only originals that own a sidecar under `formats` contribute.
    public nonisolated func existingSidecarNames(for fileNames: [String], in folder: URL) -> [String] {
        SidecarLocator.existingSidecarNames(for: fileNames, in: folder, naming: naming, formats: formats)
    }
}
