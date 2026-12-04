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

    public func sidecarURL(for fileName: String, in folder: URL) -> URL {
        folder.appending(path: sidecarName(for: fileName), directoryHint: .notDirectory)
    }
}

public enum SidecarLocator {
    /// Names of sidecars that exist for `fileNames` in `folder`, in input order
    /// and without duplicates. Used to add sidecars to a copy file list; names
    /// that do not exist are left out so the copy does not report missing files.
    public static func existingSidecarNames(
        for fileNames: [String],
        in folder: URL,
        naming: SidecarNaming,
        fileManager: FileManager = .default,
    ) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for fileName in fileNames {
            let name = naming.sidecarName(for: fileName)
            guard seen.insert(name).inserted else { continue }
            var isDirectory: ObjCBool = false
            let path = folder.appending(path: name, directoryHint: .notDirectory).path(percentEncoded: false)
            if fileManager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue {
                result.append(name)
            }
        }
        return result
    }
}
