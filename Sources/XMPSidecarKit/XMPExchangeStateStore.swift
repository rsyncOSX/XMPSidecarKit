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
///
/// The file is read again on every call, so a change made outside this
/// store (another app instance, a restored backup, a manual edit) is never
/// overwritten with stale contents. A merge reads, merges and writes without
/// suspending, so two merges on one store cannot interleave.
///
/// A file that cannot be decoded is moved aside to `<name>.corrupt` and the
/// store starts empty; `quarantinedFileURL` says where it went. Planning from
/// an empty state is safe: with no record, the two sides are compared
/// directly. A file written by a newer version of the package is never moved
/// or overwritten; it fails with `stateStoreFailed`.
public actor JSONFileExchangeStateStore: XMPExchangeStateStore {
    /// The version this package writes and reads.
    public static let fileVersion = 1

    private struct FileContents: Codable {
        var version = JSONFileExchangeStateStore.fileVersion
        var folders: [String: XMPFolderState] = [:]
    }

    private struct VersionProbe: Decodable {
        let version: Int?
    }

    private let fileURL: URL

    /// Where the last undecodable state file was moved, if one was.
    public private(set) var quarantinedFileURL: URL?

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
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
    }

    private func contents() throws -> FileContents {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return FileContents()
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
        // A newer file is not ours to judge: refuse it, never move it aside.
        if let version = (try? JSONDecoder().decode(VersionProbe.self, from: data))?.version,
           version > Self.fileVersion
        {
            throw XMPExchangeError.stateStoreFailed(
                "the state file has version \(version); this package reads version \(Self.fileVersion)",
            )
        }
        do {
            return try JSONDecoder().decode(FileContents.self, from: data)
        } catch {
            try quarantine()
            return FileContents()
        }
    }

    /// Moves the undecodable file to `<name>.corrupt`, replacing an older one.
    private func quarantine() throws {
        let target = fileURL.appendingPathExtension("corrupt")
        do {
            if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: fileURL)
            } else {
                try FileManager.default.moveItem(at: fileURL, to: target)
            }
            quarantinedFileURL = target
        } catch {
            throw XMPExchangeError.stateStoreFailed(
                "the state file is damaged and could not be moved aside: \(error.localizedDescription)",
            )
        }
    }

    static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}
