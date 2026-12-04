import Foundation

/// Which originals get a sidecar.
///
/// Editors read XMP embedded in DNG, JPEG, TIFF and HEIC files and ignore a
/// `.xmp` beside them, so those formats are skipped instead of being given a
/// sidecar no one reads. The default policy covers proprietary RAW formats.
public struct SidecarFormatPolicy: Hashable, Sendable {
    /// Lower-case extensions that get a sidecar.
    public let sidecarExtensions: Set<String>

    public init(sidecarExtensions: Set<String>) {
        self.sidecarExtensions = Set(sidecarExtensions.map { $0.lowercased() })
    }

    /// Proprietary RAW formats. DNG is not included: editors read its embedded XMP.
    public static let proprietaryRAW = SidecarFormatPolicy(sidecarExtensions: [
        "arw", "sr2", "srf", // Sony
        "nef", "nrw", // Nikon
        "cr2", "cr3", "crw", // Canon
        "raf", // Fujifilm
        "orf", // Olympus / OM System
        "rw2", // Panasonic
        "pef", "ptx", // Pentax / Ricoh
        "srw", // Samsung
        "x3f", // Sigma
        "iiq", // Phase One
        "3fr", "fff", // Hasselblad
        "dcr", "kdc", // Kodak
        "mrw", // Minolta
        "erf", // Epson
        "mef", // Mamiya
        "mos", // Leaf
        "rwl", // Leica
        "bay", // Casio
    ])

    public func usesSidecar(fileName: String) -> Bool {
        sidecarExtensions.contains(Self.pathExtension(of: fileName))
    }

    static func pathExtension(of fileName: String) -> String {
        (fileName as NSString).pathExtension.lowercased()
    }
}

/// How one original relates to a sidecar, before any file is read.
public enum SidecarAssignment: Hashable, Sendable {
    /// The original owns this sidecar name.
    case owns(sidecarName: String)
    /// The format reads embedded XMP; no sidecar.
    case embeddedXMPFormat
    /// Another original owns the same sidecar name (RAW+JPEG pairs).
    case sharedWith(owner: String)
}

public enum SidecarAssigner {
    /// Assigns sidecar names to originals.
    ///
    /// Only formats in `formats` get a sidecar. When several originals map to
    /// the same sidecar name, the first one in `fileNames` that uses a sidecar
    /// owns it, and the others are reported as `sharedWith`. Names are compared
    /// case-insensitively, as on the default macOS volumes.
    public static func assign(
        _ fileNames: [String],
        naming: SidecarNaming,
        formats: SidecarFormatPolicy,
    ) -> [String: SidecarAssignment] {
        var owners: [String: String] = [:] // lower-cased sidecar name → owning original
        var result: [String: SidecarAssignment] = [:]

        for fileName in fileNames where formats.usesSidecar(fileName: fileName) {
            let name = naming.sidecarName(for: fileName)
            let key = name.lowercased()
            if let owner = owners[key] {
                result[fileName] = .sharedWith(owner: owner)
            } else {
                owners[key] = fileName
                result[fileName] = .owns(sidecarName: name)
            }
        }
        for fileName in fileNames where result[fileName] == nil {
            let key = naming.sidecarName(for: fileName).lowercased()
            if let owner = owners[key] {
                result[fileName] = .sharedWith(owner: owner)
            } else {
                result[fileName] = .embeddedXMPFormat
            }
        }
        return result
    }
}
