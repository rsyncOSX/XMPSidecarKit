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
    /// (see `SidecarAssigner`). Entries keep the order of `items`.
    public func planExport(folder: URL, items: [XMPExchangeItem]) async throws -> XMPExchangePlan {
        try await plan(folder: folder, items: items, direction: .export)
    }

    /// What an import would do with each file. Reads sidecars and the
    /// exchange state; writes nothing.
    public func planImport(folder: URL, items: [XMPExchangeItem]) async throws -> XMPExchangePlan {
        try await plan(folder: folder, items: items, direction: .import)
    }

    private func plan(
        folder: URL,
        items: [XMPExchangeItem],
        direction: XMPExchangeDirection,
    ) async throws -> XMPExchangePlan {
        let state = try await store.load(folder: folder)
        let planner = XMPExchangePlanner(folder: folder, naming: naming, formats: formats, state: state)
        return planner.plan(items, direction: direction)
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
    /// Throws `XMPExchangeError.stateStoreFailed` before touching any file if
    /// the exchange state cannot be loaded. If it cannot be saved afterwards,
    /// throws `XMPStateSaveError`, which carries the results: sidecars were
    /// written and `importValue`s are still for the host to store. Sidecars
    /// written before a failed save are found in step by the next plan.
    public func apply(
        _ plan: XMPExchangePlan,
        resolutions: [String: ConflictResolution] = [:],
    ) async throws -> [XMPApplyResult] {
        // Fail before writing anything if the state store is unusable.
        _ = try await store.load(folder: plan.folder)
        let applier = XMPExchangeApplier(
            plan: plan,
            resolutions: resolutions,
            metadataDate: now(),
            timeZone: timeZone,
        )
        let (results, records) = applier.run()
        if !records.isEmpty {
            do {
                try await store.merge(records, folder: plan.folder)
            } catch {
                throw XMPStateSaveError(
                    results: results,
                    error: error as? XMPExchangeError ?? .stateStoreFailed(error.localizedDescription),
                )
            }
        }
        return results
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
