import Foundation

/// Plans and applies rating exchanges between a host and XMP sidecars.
///
/// The host passes plain folder URLs it already has access to; the engine
/// never resolves security-scoped bookmarks.
///
/// Planning is implemented (step 2). Applying a plan and recording state are
/// step 3 and currently throw `notImplemented`.
public actor XMPExchangeEngine {
    public let naming: SidecarNaming
    public let formats: SidecarFormatPolicy
    private let store: any XMPExchangeStateStore

    public init(
        naming: SidecarNaming,
        formats: SidecarFormatPolicy = .proprietaryRAW,
        store: any XMPExchangeStateStore,
    ) {
        self.naming = naming
        self.formats = formats
        self.store = store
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

    /// Export: patches or creates sidecars, sets `xmp:MetadataDate`, verifies
    /// each result by reading it back, swaps it in atomically and records state
    /// for each successful file.
    /// Import: returns values for the host to apply; nothing is recorded until
    /// the host calls `recordImported(_:in:)`.
    public func apply(
        _: XMPExchangePlan,
        resolutions _: [String: ConflictResolution] = [:],
    ) async throws -> [XMPApplyResult] {
        throw XMPExchangeError.notImplemented("apply")
    }

    /// Import only: call after the host has stored the imported ratings.
    public func recordImported(_: [XMPApplyResult], in _: XMPExchangePlan) async throws {
        throw XMPExchangeError.notImplemented("recordImported")
    }

    /// Names on disk of sidecars that exist for these files, for the copy file
    /// list. Only originals that own a sidecar under `formats` contribute.
    public nonisolated func existingSidecarNames(for fileNames: [String], in folder: URL) -> [String] {
        SidecarLocator.existingSidecarNames(for: fileNames, in: folder, naming: naming, formats: formats)
    }
}
