import Foundation

/// What was true after the last successful exchange of one file.
public struct XMPExchangeRecord: Hashable, Sendable, Codable {
    /// The rating both sides agreed on.
    public let rating: XMPRating?
    /// SHA-256 of the sidecar bytes after the exchange.
    public let sidecarDigest: String

    public init(rating: XMPRating?, sidecarDigest: String) {
        self.rating = rating
        self.sidecarDigest = sidecarDigest
    }
}

/// Per-folder exchange state, keyed by original file name.
public struct XMPFolderState: Hashable, Sendable, Codable {
    public var records: [String: XMPExchangeRecord]

    public init(records: [String: XMPExchangeRecord] = [:]) {
        self.records = records
    }
}

/// Persists exchange state. The host chooses where; the package never picks
/// a location inside the sandbox on its own.
public protocol XMPExchangeStateStore: Sendable {
    func load(folder: URL) async throws -> XMPFolderState
    func save(_ state: XMPFolderState, folder: URL) async throws
    /// Adds or replaces `records` for `folder`, keeping the others. The
    /// engine saves through this, so a store that does the load, merge and
    /// save without suspending in between never loses a concurrent update.
    func merge(_ records: [String: XMPExchangeRecord], folder: URL) async throws
}

public extension XMPExchangeStateStore {
    /// Load, merge and save. Stores that can suspend between the load and the
    /// save should implement `merge` themselves.
    func merge(_ records: [String: XMPExchangeRecord], folder: URL) async throws {
        var state = try await load(folder: folder)
        state.records.merge(records) { _, new in new }
        try await save(state, folder: folder)
    }
}

/// Stores all folders in one JSON file.
public actor JSONFileExchangeStateStore: XMPExchangeStateStore {
    private struct FileContents: Codable {
        var version = 1
        var folders: [String: XMPFolderState] = [:]
    }

    private let fileURL: URL
    private var cache: FileContents?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load(folder: URL) async throws -> XMPFolderState {
        try contents().folders[Self.key(for: folder)] ?? XMPFolderState()
    }

    public func save(_ state: XMPFolderState, folder: URL) async throws {
        var updated = try contents()
        updated.folders[Self.key(for: folder)] = state
        try write(updated)
    }

    /// Runs without suspending, so two merges on this actor cannot interleave.
    public func merge(_ records: [String: XMPExchangeRecord], folder: URL) async throws {
        var updated = try contents()
        let key = Self.key(for: folder)
        var state = updated.folders[key] ?? XMPFolderState()
        state.records.merge(records) { _, new in new }
        updated.folders[key] = state
        try write(updated)
    }

    private func write(_ updated: FileContents) throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(updated)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
            )
            try data.write(to: fileURL, options: .atomic)
            cache = updated
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
    }

    private func contents() throws -> FileContents {
        if let cache {
            return cache
        }
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            let empty = FileContents()
            cache = empty
            return empty
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(FileContents.self, from: data)
            cache = decoded
            return decoded
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
    }

    static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}
