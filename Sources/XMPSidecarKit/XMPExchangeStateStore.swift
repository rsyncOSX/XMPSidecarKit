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
/// overwritten with stale contents. Every read and every read-merge-write
/// holds an advisory lock (`flock`) on `<name>.lock` beside the file, so
/// stores in different processes, or several stores on one file in one
/// process, never lose each other's records.
///
/// Damage is contained as far as it can be:
/// - A record that cannot be decoded (for example a rating of 99) is
///   dropped; the rest of the file is kept.
/// - A file that is not a state file at all is moved aside to
///   `<name>.corrupt-<date>-<id>` and the store starts empty;
///   `quarantinedFileURL` says where it went.
/// - A file with a newer `version` is never moved or overwritten; it fails
///   with `stateStoreFailed`. A missing `version` reads as version 1.
///
/// Planning from an empty or partial state is safe: with no record, the two
/// sides are compared directly.
public actor JSONFileExchangeStateStore: XMPExchangeStateStore {
    /// The version this package writes and reads.
    public static let fileVersion = 1

    private let fileURL: URL
    private let lockURL: URL

    /// Where the last undecodable state file was moved, if one was.
    public private(set) var quarantinedFileURL: URL?
    /// How many undecodable records the last read dropped.
    public private(set) var droppedRecordCount = 0

    public init(fileURL: URL) {
        self.fileURL = fileURL
        lockURL = fileURL.appendingPathExtension("lock")
    }

    public func load(folder: URL) async throws -> XMPFolderState {
        try withLock {
            try contents().folders[Self.key(for: folder)] ?? XMPFolderState()
        }
    }

    public func save(_ state: XMPFolderState, folder: URL) async throws {
        try withLock {
            var updated = try contents()
            updated.folders[Self.key(for: folder)] = state
            try write(updated)
        }
    }

    /// Reads, merges and writes under the file lock, without suspending.
    public func merge(_ records: [String: XMPExchangeRecord], folder: URL) async throws {
        try withLock {
            var updated = try contents()
            let key = Self.key(for: folder)
            var state = updated.folders[key] ?? XMPFolderState()
            state.records.merge(records) { _, new in new }
            updated.folders[key] = state
            try write(updated)
        }
    }

    // MARK: - Locking

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
            )
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
        let descriptor = open(lockURL.path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw XMPExchangeError.stateStoreFailed("the lock file could not be opened (errno \(errno))")
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw XMPExchangeError.stateStoreFailed("the state file could not be locked (errno \(errno))")
            }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    // MARK: - Reading and writing

    private func write(_ updated: StateFile) throws {
        var updated = updated
        updated.version = Self.fileVersion
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(updated)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
    }

    private func contents() throws -> StateFile {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            droppedRecordCount = 0
            return StateFile()
        } catch {
            throw XMPExchangeError.stateStoreFailed(error.localizedDescription)
        }
        let decoded: StateFile
        do {
            decoded = try JSONDecoder().decode(StateFile.self, from: data)
        } catch {
            try quarantine()
            droppedRecordCount = 0
            return StateFile()
        }
        // A newer file is not ours to judge: refuse it, never move it aside.
        guard decoded.version <= Self.fileVersion else {
            throw XMPExchangeError.stateStoreFailed(
                "the state file has version \(decoded.version); this package reads version \(Self.fileVersion)",
            )
        }
        droppedRecordCount = decoded.droppedRecordCount
        return decoded
    }

    /// Moves the undecodable file aside under a name of its own, so an
    /// earlier quarantined file is never in the way or overwritten.
    private func quarantine() throws {
        let stamp = Self.quarantineStamp.string(from: Date())
        let id = UUID().uuidString.prefix(8)
        let target = fileURL.deletingLastPathComponent().appending(
            path: "\(fileURL.lastPathComponent).corrupt-\(stamp)-\(id)",
            directoryHint: .notDirectory,
        )
        do {
            try FileManager.default.moveItem(at: fileURL, to: target)
            quarantinedFileURL = target
        } catch {
            throw XMPExchangeError.stateStoreFailed(
                "the state file is damaged and could not be moved aside: \(error.localizedDescription)",
            )
        }
    }

    private static let quarantineStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }()

    static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}

/// The JSON file. Decoding drops records it cannot read instead of failing
/// the whole file; anything else that does not fit still fails.
struct StateFile: Codable {
    var version = JSONFileExchangeStateStore.fileVersion
    var folders: [String: XMPFolderState] = [:]
    /// Records left out while decoding. Not written.
    var droppedRecordCount = 0

    init() {}

    private enum CodingKeys: String, CodingKey {
        case version, folders
    }

    private struct FolderFile: Decodable {
        var records: [String: LenientRecord]
    }

    private struct LenientRecord: Decodable {
        let record: XMPExchangeRecord?

        init(from decoder: any Decoder) throws {
            record = try? XMPExchangeRecord(from: decoder)
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Files written before the version was checked may lack it.
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        let files = try container.decodeIfPresent([String: FolderFile].self, forKey: .folders) ?? [:]
        for (key, file) in files {
            var records: [String: XMPExchangeRecord] = [:]
            for (name, lenient) in file.records {
                if let record = lenient.record {
                    records[name] = record
                } else {
                    droppedRecordCount += 1
                }
            }
            folders[key] = XMPFolderState(records: records)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(folders, forKey: .folders)
    }
}
