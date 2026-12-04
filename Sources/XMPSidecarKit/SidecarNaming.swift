import Foundation

/// How a sidecar file is named next to its original.
public enum SidecarNaming: String, Sendable, Codable, CaseIterable {
    /// `_DSC1234.ARW` → `_DSC1234.xmp` (Lightroom Classic, Capture One).
    case replaceExtension
    /// `_DSC1234.ARW` → `_DSC1234.ARW.xmp` (darktable).
    case appendExtension

    public static let sidecarExtension = "xmp"

    /// The sidecar file name for an original file name.
    public func sidecarName(for fileName: String) -> String {
        switch self {
        case .replaceExtension:
            let base = (fileName as NSString).deletingPathExtension
            return base + "." + Self.sidecarExtension
        case .appendExtension:
            return fileName + "." + Self.sidecarExtension
        }
    }

    /// A single path component: not empty, `.` or `..`, and without `/`.
    static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
    }

    /// A plain file name with the `.xmp` extension in any case. Names taken
    /// from a plan are checked with this before a file is read or written.
    static func isSidecarFileName(_ name: String) -> Bool {
        isPlainFileName(name) && (name as NSString).pathExtension.lowercased() == sidecarExtension
    }

    /// The sidecar URL for an original in `folder`, or `nil` when `fileName`
    /// is not a single path component (such as `../x/IMG.ARW`).
    public func sidecarURL(for fileName: String, in folder: URL) -> URL? {
        guard Self.isPlainFileName(fileName) else { return nil }
        return folder.appending(path: sidecarName(for: fileName), directoryHint: .notDirectory)
    }
}

public enum SidecarLocator {
    /// Names of sidecars that exist for `fileNames` in `folder`, in input order
    /// and without duplicates. Used to add sidecars to a copy file list.
    ///
    /// Only originals that own a sidecar under `formats` contribute (see
    /// `SidecarAssigner`). Existing files are matched case-insensitively and
    /// returned with their name on disk, so `_DSC1.XMP` is found for
    /// `_DSC1.ARW`. Names that do not exist are left out so the copy does not
    /// report missing files.
    public static func existingSidecarNames(
        for fileNames: [String],
        in folder: URL,
        naming: SidecarNaming,
        formats: SidecarFormatPolicy = .proprietaryRAW,
        fileManager: FileManager = .default,
    ) -> [String] {
        let onDisk = sidecarFilesOnDisk(in: folder, fileManager: fileManager)
        let assignments = SidecarAssigner.assign(fileNames, naming: naming, formats: formats)
        var seen = Set<String>()
        var result: [String] = []
        for fileName in fileNames {
            guard case let .owns(sidecarName) = assignments[fileName],
                  let actual = onDisk[sidecarName.lowercased()],
                  seen.insert(actual).inserted
            else { continue }
            result.append(actual)
        }
        return result
    }

    /// The name on disk of the sidecar for `fileName`, matched case-insensitively.
    /// `nil` when the format does not use a sidecar under `formats`. This
    /// scans the folder on each call; use `existingSidecarNames` for many files.
    public static func existingSidecarName(
        for fileName: String,
        in folder: URL,
        naming: SidecarNaming,
        formats: SidecarFormatPolicy = .proprietaryRAW,
        fileManager: FileManager = .default,
    ) -> String? {
        guard SidecarNaming.isPlainFileName(fileName), formats.usesSidecar(fileName: fileName) else { return nil }
        return sidecarFilesOnDisk(in: folder, fileManager: fileManager)[naming.sidecarName(for: fileName).lowercased()]
    }

    /// Entries with an `.xmp` extension in any case, keyed by lower-cased name.
    /// With `regularFilesOnly` false, symbolic links and folders are included
    /// too, so a write never takes them for a missing sidecar.
    static func sidecarFilesOnDisk(
        in folder: URL,
        fileManager: FileManager,
        regularFilesOnly: Bool = true,
    ) -> [String: String] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsSubdirectoryDescendants],
        )) ?? []
        var result: [String: String] = [:]
        for url in contents where url.pathExtension.lowercased() == SidecarNaming.sidecarExtension {
            if regularFilesOnly {
                guard isRegularFile(url) else { continue }
            }
            let name = url.lastPathComponent
            result[name.lowercased()] = result[name.lowercased()] ?? name
        }
        return result
    }

    /// A regular file, not a symbolic link or folder.
    static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}
