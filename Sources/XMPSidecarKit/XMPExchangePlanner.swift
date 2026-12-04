import Foundation

/// Decides what an export or import does with each file. Reads sidecars but
/// writes nothing.
///
/// Ratings are compared after normalising: an XMP rating of `0` (unrated) is
/// treated the same as no rating. "Changed" means different from the record
/// of the last successful exchange; with no record, the two sides are compared
/// directly. File modification times are never used.
struct XMPExchangePlanner {
    let folder: URL
    let naming: SidecarNaming
    let formats: SidecarFormatPolicy
    let state: XMPFolderState
    var fileManager: FileManager = .default

    /// What is known about one sidecar while planning.
    enum SidecarStatus {
        case missing
        case read(XMPSidecarSnapshot)
        case failed(XMPExchangeError)
    }

    /// Throws `CancellationError` if the task is cancelled; it checks before
    /// each file. Reports progress after each file.
    func plan(
        _ items: [XMPExchangeItem],
        direction: XMPExchangeDirection,
        progress: XMPProgressHandler? = nil,
    ) throws -> XMPExchangePlan {
        // One entry per file name: the first item wins. Entries are identified
        // by file name, and a repeated name would otherwise share its own sidecar.
        var repeats: [String: Int] = [:]
        let items = items.filter { item in
            if let count = repeats[item.fileName] {
                repeats[item.fileName] = count + 1
                return false
            }
            repeats[item.fileName] = 0
            return true
        }
        let assignments = SidecarAssigner.assign(items.map(\.fileName), naming: naming, formats: formats)
        // Links and folders too: a name that exists must never plan as a new sidecar.
        let onDisk = SidecarLocator.sidecarFilesOnDisk(in: folder, fileManager: fileManager, regularFilesOnly: false)

        var entries: [XMPPlanEntry] = []
        entries.reserveCapacity(items.count)
        for item in items {
            try Task.checkCancellation()
            entries.append(planEntry(for: item, assignment: assignments[item.fileName], onDisk: onDisk, direction: direction))
            progress?(XMPExchangeProgress(
                phase: .planning,
                completed: entries.count,
                total: items.count,
                fileName: item.fileName,
            ))
        }
        let noted = entries.map { entry -> XMPPlanEntry in
            guard let count = repeats[entry.fileName], count > 0 else { return entry }
            return entry.adding(.repeatedItemsIgnored(count))
        }
        return XMPExchangePlan(folder: folder, direction: direction, naming: naming, entries: noted)
    }

    private func planEntry(
        for item: XMPExchangeItem,
        assignment: SidecarAssignment?,
        onDisk: [String: String],
        direction: XMPExchangeDirection,
    ) -> XMPPlanEntry {
        let appRating = Self.normalised(item.appRating)
        guard SidecarNaming.isPlainFileName(item.fileName) else {
            return failed(
                item.fileName,
                appRating: appRating,
                error: .unreadableSidecar("\"\(item.fileName)\" is not a file name in the folder"),
            )
        }
        switch assignment {
        case let .owns(newName):
            let diskName = onDisk[newName.lowercased()]
            let status = diskName.map { readSidecar(named: $0, direction: direction) } ?? .missing
            return entry(
                for: item.fileName,
                appRating: appRating,
                sidecarName: diskName ?? newName,
                status: status,
                direction: direction,
            )
        case let .sharedWith(owner):
            return skipped(item.fileName, appRating: appRating, reason: .sidecarSharedWith(owner))
        case .embeddedXMPFormat, nil:
            return skipped(item.fileName, appRating: appRating, reason: .embeddedXMPFormat)
        }
    }

    // MARK: - One file

    private func entry(
        for fileName: String,
        appRating: XMPRating?,
        sidecarName: String,
        status: SidecarStatus,
        direction: XMPExchangeDirection,
    ) -> XMPPlanEntry {
        func make(
            _ action: XMPPlanEntry.Action,
            sidecarRating: XMPRating? = nil,
            digest: String? = nil,
            notices: [XMPPlanEntry.Notice] = [],
        ) -> XMPPlanEntry {
            XMPPlanEntry(
                fileName: fileName,
                sidecarName: sidecarName,
                appRating: appRating,
                sidecarRating: sidecarRating,
                action: action,
                observedSidecarDigest: digest,
                notices: notices,
            )
        }

        let snapshot: XMPSidecarSnapshot
        switch status {
        case let .failed(error):
            return make(.failed(error))
        case .missing:
            return make(Self.missingSidecarAction(appRating: appRating, direction: direction))
        case let .read(read):
            snapshot = read
        }

        let sidecarRating = Self.normalised(snapshot.rating)
        let notices: [XMPPlanEntry.Notice] = snapshot.microsoftPhotoRating.map {
            [.microsoftPhotoRatingPresent($0)]
        } ?? []

        // Sidecars the package must not change, or cannot read reliably.
        if let text = snapshot.unsupportedRatingText {
            return make(.skipped(.unsupportedRating(text)), digest: snapshot.digest, notices: notices)
        }
        if snapshot.formIssue != nil {
            return make(
                .skipped(.unsupportedXMPForm),
                sidecarRating: sidecarRating,
                digest: snapshot.digest,
                notices: notices,
            )
        }

        let action = Self.action(
            appRating: appRating,
            sidecarRating: sidecarRating,
            sidecarDigest: snapshot.digest,
            record: state.records[fileName],
            direction: direction,
        )
        // The Windows rating matters only when RawCull would write the sidecar.
        let shown = Self.writesSidecar(action) ? notices : []
        return make(action, sidecarRating: sidecarRating, digest: snapshot.digest, notices: shown)
    }

    /// Import only reads, so it follows a symbolic link to a regular file.
    /// Export never does: it would replace the link with a file.
    private func readSidecar(named name: String, direction: XMPExchangeDirection) -> SidecarStatus {
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        let target = direction == .import ? url.resolvingSymlinksInPath() : url
        guard SidecarLocator.isRegularFile(target) else {
            return .failed(.unreadableSidecar("\(name) is not a regular file"))
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failed(.unreadableSidecar(error.localizedDescription))
        }
        do {
            return try .read(XMPSidecarReader.read(data))
        } catch let error as XMPExchangeError {
            return .failed(error)
        } catch {
            return .failed(.malformedXMP(error.localizedDescription))
        }
    }

    private func skipped(_ fileName: String, appRating: XMPRating?, reason: XMPSkipReason) -> XMPPlanEntry {
        XMPPlanEntry(
            fileName: fileName,
            sidecarName: "",
            appRating: appRating,
            sidecarRating: nil,
            action: .skipped(reason),
            observedSidecarDigest: nil,
        )
    }

    private func failed(_ fileName: String, appRating: XMPRating?, error: XMPExchangeError) -> XMPPlanEntry {
        XMPPlanEntry(
            fileName: fileName,
            sidecarName: "",
            appRating: appRating,
            sidecarRating: nil,
            action: .failed(error),
            observedSidecarDigest: nil,
        )
    }

    // MARK: - Rules

    /// The change-detection table of the design, for a sidecar that exists and
    /// can be changed.
    static func action(
        appRating: XMPRating?,
        sidecarRating: XMPRating?,
        sidecarDigest: String,
        record: XMPExchangeRecord?,
        direction: XMPExchangeDirection,
    ) -> XMPPlanEntry.Action {
        let appRating = normalised(appRating)
        let sidecarRating = normalised(sidecarRating)
        guard let record else {
            return firstExchange(appRating: appRating, sidecarRating: sidecarRating, direction: direction)
        }
        let appChanged = appRating != normalised(record.rating)
        let sidecarChanged = sidecarDigest != record.sidecarDigest
        let sidecarRatingChanged = sidecarChanged && sidecarRating != normalised(record.rating)

        switch (appChanged, sidecarRatingChanged) {
        case (false, false):
            // Includes a sidecar edited elsewhere without touching the rating.
            return .unchanged
        case (true, false):
            switch direction {
            // A record with a rating, now cleared in the app: the photographer
            // unrated the file, so the sidecar follows.
            case .export: return appRating == nil ? .clearSidecarRating : .updateSidecar
            case .import: return .skipped(.appNewer)
            }
        case (false, true):
            switch direction {
            case .export: return .skipped(.sidecarNewer)
            case .import: return .importRating(sidecarRating)
            }
        case (true, true):
            return appRating == sidecarRating ? .unchanged : .conflict
        }
    }

    /// No record of an earlier exchange: compare the two sides directly.
    static func firstExchange(
        appRating: XMPRating?,
        sidecarRating: XMPRating?,
        direction: XMPExchangeDirection,
    ) -> XMPPlanEntry.Action {
        switch (normalised(appRating), normalised(sidecarRating), direction) {
        case (nil, nil, .export), (nil, _?, .export):
            .skipped(.noAppDecision)
        case (nil, nil, .import), (_?, nil, .import):
            .skipped(.noSidecarRating)
        case (_?, nil, .export):
            .updateSidecar
        case let (nil, sidecar?, .import):
            .importRating(sidecar)
        case let (app?, sidecar?, _):
            app == sidecar ? .unchanged : .conflict
        }
    }

    /// No sidecar on disk, whether or not there was one at the last exchange.
    /// A deleted sidecar never clears a rating in the app.
    static func missingSidecarAction(appRating: XMPRating?, direction: XMPExchangeDirection) -> XMPPlanEntry.Action {
        switch (direction, appRating) {
        case (.export, nil): .skipped(.noAppDecision)
        case (.export, _?): .createSidecar
        case (.import, _): .skipped(.noSidecarRating)
        }
    }

    static func normalised(_ rating: XMPRating?) -> XMPRating? {
        rating?.isUnrated == true ? nil : rating
    }

    static func writesSidecar(_ action: XMPPlanEntry.Action) -> Bool {
        switch action {
        case .createSidecar, .updateSidecar, .clearSidecarRating, .conflict: true
        default: false
        }
    }
}
