import Foundation

/// Plans and applies rating exchanges between a host and XMP sidecars.
///
/// The host passes plain folder URLs it already has access to; the engine
/// never resolves security-scoped bookmarks.
///
/// Scaffold: planning, merging and writing follow the implementation order in
/// the XMPSidecarKit design (steps 1–3) and currently throw `notImplemented`.
public actor XMPExchangeEngine {
    public let naming: SidecarNaming
    private let store: any XMPExchangeStateStore

    public init(naming: SidecarNaming, store: any XMPExchangeStateStore) {
        self.naming = naming
        self.store = store
    }

    public func planExport(folder _: URL, items _: [XMPExchangeItem]) async throws -> XMPExchangePlan {
        throw XMPExchangeError.notImplemented("planExport")
    }

    public func planImport(folder _: URL, items _: [XMPExchangeItem]) async throws -> XMPExchangePlan {
        throw XMPExchangeError.notImplemented("planImport")
    }

    /// Export: writes sidecars and records state for each successful file.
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

    /// Names of sidecars that exist for these files, for the copy file list.
    public nonisolated func existingSidecarNames(for fileNames: [String], in folder: URL) -> [String] {
        SidecarLocator.existingSidecarNames(for: fileNames, in: folder, naming: naming)
    }
}
