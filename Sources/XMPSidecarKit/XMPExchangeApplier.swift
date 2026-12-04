import Foundation

/// Carries out a plan: writes sidecars for an export, hands back values for an
/// import, and works out which exchange records to save.
///
/// Every file is handled on its own. A file that fails is reported and never
/// recorded; the others go ahead. Before a sidecar is written, its current
/// bytes are compared with what the plan saw, so a file changed in the
/// meantime is refused as `staleSidecar` instead of being overwritten.
struct XMPExchangeApplier {
    let plan: XMPExchangePlan
    let resolutions: [String: ConflictResolution]
    let metadataDate: Date
    let timeZone: TimeZone
    var fileManager: FileManager = .default
    var progress: XMPProgressHandler?

    /// Results in plan order, plus the records to save for files that are now
    /// in step on both sides. Checks for cancellation before each file; once
    /// cancelled, the remaining entries are reported as `cancelled`.
    func run() -> (results: [XMPApplyResult], records: [String: XMPExchangeRecord]) {
        var results: [XMPApplyResult] = []
        var records: [String: XMPExchangeRecord] = [:]
        results.reserveCapacity(plan.entries.count)
        for entry in plan.entries {
            if Task.isCancelled {
                results.append(XMPApplyResult(fileName: entry.fileName, outcome: .cancelled))
                continue
            }
            let (outcome, record) = apply(entry)
            results.append(XMPApplyResult(fileName: entry.fileName, outcome: outcome))
            if let record {
                records[entry.fileName] = record
            }
            progress?(XMPExchangeProgress(
                phase: .applying,
                completed: results.count,
                total: plan.entries.count,
                fileName: entry.fileName,
            ))
        }
        return (results, records)
    }

    // MARK: - One entry

    private func apply(_ entry: XMPPlanEntry) -> (XMPApplyResult.Outcome, XMPExchangeRecord?) {
        // Plans are public values; never follow a name out of the folder.
        // Only skipped and failed entries may lack a sidecar name.
        let needsSidecar = switch entry.action {
        case .skipped, .failed: false
        default: true
        }
        if needsSidecar || !entry.sidecarName.isEmpty, !SidecarNaming.isSidecarFileName(entry.sidecarName) {
            return (.failed(.invalidSidecarName(entry.sidecarName)), nil)
        }
        switch entry.action {
        case .createSidecar, .updateSidecar:
            return write(entry, rating: entry.appRating)

        case .clearSidecarRating:
            // Only ever an existing sidecar: a missing one has nothing to clear.
            guard entry.observedSidecarDigest != nil else { return (.failed(.staleSidecar), nil) }
            return write(entry, rating: .unrated)

        case .unchanged:
            // Both sides agree. Record the current bytes, so a sidecar edited
            // elsewhere without touching the rating is not flagged next time.
            guard let digest = entry.observedSidecarDigest else { return (.unchanged, nil) }
            // If the sidecar changed after planning, record nothing; the next
            // plan looks at it again.
            guard currentDigest(of: entry) == digest else { return (.unchanged, nil) }
            return (.unchanged, XMPExchangeRecord(rating: entry.appRating, sidecarDigest: digest))

        case let .importRating(rating):
            guard currentDigest(of: entry) == entry.observedSidecarDigest else { return (.failed(.staleSidecar), nil) }
            return (.importValue(rating), nil)

        case .conflict:
            return resolve(entry)

        case .skipped:
            return (.skipped, nil)

        case let .failed(error):
            return (.failed(error), nil)
        }
    }

    private func resolve(_ entry: XMPPlanEntry) -> (XMPApplyResult.Outcome, XMPExchangeRecord?) {
        switch resolutions[entry.fileName] ?? .skip {
        case .skip:
            return (.skipped, nil)

        case .keepSidecar:
            // The host stores the sidecar's rating, then calls `recordImported`.
            guard currentDigest(of: entry) == entry.observedSidecarDigest else { return (.failed(.staleSidecar), nil) }
            return (.importValue(entry.sidecarRating), nil)

        case .keepApp:
            switch plan.direction {
            case .export:
                // An explicit choice, so an unrated app value is written as 0.
                return write(entry, rating: entry.appRating ?? .unrated)
            case .import:
                // Import never writes sidecars. The conflict stays until an
                // export writes the app's rating.
                return (.skipped, nil)
            }
        }
    }

    // MARK: - Writing

    private func write(_ entry: XMPPlanEntry, rating: XMPRating?) -> (XMPApplyResult.Outcome, XMPExchangeRecord?) {
        guard let rating else { return (.skipped, nil) }
        let url = plan.folder.appending(path: entry.sidecarName, directoryHint: .notDirectory)

        // The sidecar must be exactly as the plan saw it: absent for a new
        // sidecar, the same bytes for an existing one.
        let existing: Data?
        if let observed = entry.observedSidecarDigest {
            guard let data = try? Data(contentsOf: url), SidecarDigest.sha256(data) == observed else {
                return (.failed(.staleSidecar), nil)
            }
            existing = data
        } else {
            guard sidecarOnDisk(for: entry) == nil else { return (.failed(.staleSidecar), nil) }
            existing = nil
        }

        let bytes: Data
        do {
            bytes = try XMPSidecarPatcher.updatedSidecar(
                from: existing,
                rating: rating,
                metadataDate: metadataDate,
                timeZone: timeZone,
            )
        } catch let error as XMPExchangeError {
            return (.failed(error), nil)
        } catch {
            return (.failed(.writeFailed(error.localizedDescription)), nil)
        }

        do {
            try AtomicFileWriter.write(bytes, to: url, replacing: existing != nil, fileManager: fileManager)
        } catch let error as XMPExchangeError {
            return (.failed(error), nil)
        } catch {
            return (.failed(.writeFailed(error.localizedDescription)), nil)
        }
        let recorded = XMPExchangePlanner.normalised(rating)
        return (.written, XMPExchangeRecord(rating: recorded, sidecarDigest: SidecarDigest.sha256(bytes)))
    }

    private func currentDigest(of entry: XMPPlanEntry) -> String? {
        guard !entry.sidecarName.isEmpty else { return nil }
        let url = plan.folder.appending(path: entry.sidecarName, directoryHint: .notDirectory)
        return (try? Data(contentsOf: url)).map(SidecarDigest.sha256)
    }

    /// Any file that matches the entry's sidecar name in another case.
    private func sidecarOnDisk(for entry: XMPPlanEntry) -> String? {
        SidecarLocator.sidecarFilesOnDisk(in: plan.folder, fileManager: fileManager, regularFilesOnly: false)[
            entry.sidecarName.lowercased(),
        ]
    }
}

/// Writes a file so that readers see either the old or the new bytes, never a
/// partial file: write a temporary file in the same folder, then swap it in.
enum AtomicFileWriter {
    static func write(_ data: Data, to url: URL, replacing: Bool, fileManager: FileManager = .default) throws {
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appending(
            path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp",
            directoryHint: .notDirectory,
        )
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
        } catch {
            // A partial write (a full card) can leave the temporary file.
            try? fileManager.removeItem(at: temporary)
            throw XMPExchangeError.writeFailed(error.localizedDescription)
        }
        do {
            if replacing {
                _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
            } else {
                // Fails if a file appeared in the meantime; nothing is overwritten.
                try fileManager.moveItem(at: temporary, to: url)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
            if !replacing, fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
                throw XMPExchangeError.staleSidecar
            }
            throw XMPExchangeError.writeFailed(error.localizedDescription)
        }
    }
}
