# XMPSidecarKit

Exchange star ratings and reject state between a macOS photo app and editors
through XMP sidecar files beside the originals. The host keeps ownership of its
rating store, file access and presentation.

**Requirements:** Swift 6.2+, macOS 26+. **Status:** 1.0.0, stable API.
MIT licensed. No external package dependencies.

```swift
.package(url: "https://github.com/rsyncOSX/XMPSidecarKit.git", from: "1.0.0")
```

Design: [XMPSidecarKit Design](https://techrawcull.netlify.app/docs/packages/xmpsidecarkit/)
in the RawCull technical documentation.

## Products

| Import | Responsibility |
| --- | --- |
| `XMPSidecarKit` | Ratings, sidecar naming and format rules, exchange planning, XMP read (ImageIO) and text patch, atomic writes, exchange-state store |
| `XMPSidecarUI` | Optional SwiftUI list of plan entries with per-file conflict choice and notices |

## What it does and does not do

- Finds `xmp:Rating` by namespace URI (`http://ns.adobe.com/xap/1.0/`), not by
  prefix, so `xap:` and other prefixes work.
- Changes only the rating and `xmp:MetadataDate` by patching their value text;
  every other byte stays the same. Each write is verified by reading it back.
- Writes sidecars for proprietary RAW formats only. DNG, JPEG, TIFF and HEIC
  are skipped because editors read the XMP inside those files. In RAW+JPEG
  pairs the sidecar belongs to the RAW file.
- Detects changes on both sides against the last exchange, never by timestamp.
  Conflicts are reported for the user to resolve.
- A rating cleared in the app after an exchange is exported as `0`
  (`clearSidecarRating`). Without an earlier exchange, an unrated file is no
  decision and its sidecar is left alone.
- Never writes into image files, never creates a sidecar for a file without a
  decision, and never resolves security-scoped bookmarks.
- Works in XMP values only (`-1` reject, `0` unrated, `1...5` stars). Host
  meanings such as a "keeper" state are mapped by the host.
- Not a general XMP library: no arrays, structures, aliases or embedding. See
  the design's comparison with the Adobe XMP Toolkit SDK.

## Editors

Tested against sidecars from these editors. "Real" fixtures are files the
editor wrote, kept byte for byte (personal values such as a camera serial
number are masked); "reconstructed" ones are written by hand to the editor's
published layout until a real file is available.

| Editor | Naming | Rating form | Fixture |
| --- | --- | --- | --- |
| DxO PhotoLab | `replaceExtension` | Element | Real, plus the same file after an in-place edit by the kit |
| Lightroom Classic, Adobe Bridge, Camera Raw | `replaceExtension` | Attribute | Real, from Adobe Bridge (Camera Raw 19.0); Lightroom Classic writes through the same Adobe XMP Core 7.0 |
| ExifTool | Either, set by its `-o` pattern (`%f.xmp` or `%f.%e.xmp`) | Element, in its own `rdf:Description` | Real (ExifTool 13.65) |
| Capture One | `replaceExtension` | Element | Reconstructed |
| darktable | `appendExtension` (`IMG.ARW.xmp`) | Attribute | Reconstructed |

For each, the tests read the rating and `xmp:MetadataDate` and check that a
patch changes only those values. The real fixtures are also rejected and
cleared and taken through an export or import round trip, as is darktable's
`appendExtension` naming. Labels, keywords and develop settings are left
as the editor wrote them. Adobe applications write label names (Bridge's
default is `Approved` where Lightroom writes `Green`); the kit does not read or
change labels.

## Status

All pieces of the design are implemented in 1.0.0.

| Piece | State |
| --- | --- |
| `XMPRating`, `SidecarNaming`, `SidecarFormatPolicy`, `SidecarAssigner` | Implemented, tested |
| `SidecarLocator` (case-insensitive, format-aware) | Implemented, tested |
| `JSONFileExchangeStateStore`, XMP date formatting | Implemented, tested |
| `XMPSidecarReader` (ImageIO), `XMPTextLayout`, `XMPSidecarPatcher`, `XMPSidecarVerifier` | Implemented, tested |
| `planExport`, `planImport` (`XMPExchangePlanner`) | Implemented, tested |
| `apply`, `recordImported` (`XMPExchangeApplier`, `AtomicFileWriter`) | Implemented, tested |
| Plan, entry, notice and result types; `XMPNamespace` | Implemented |
| `XMPSidecarUI.XMPExchangePlanList` | Implemented; exercised by the RawCullXMP test app, no automated tests |

Fixtures and their sources are listed in
`Tests/XMPSidecarKitTests/Fixtures/README.md`.

## Usage sketch

```swift
import XMPSidecarKit

let engine = XMPExchangeEngine(
    naming: .replaceExtension,
    formats: .proprietaryRAW,
    store: JSONFileExchangeStateStore(fileURL: stateURL),
)

// Export. Every step can report progress, and cancelling the task stops it
// between files.
let plan = try await engine.planExport(folder: catalogFolder, items: items) { progress in
    Task { @MainActor in model.progress = progress.fractionCompleted }
}
// show plan.entries, collect resolutions for plan.conflicts
let outcome = await engine.apply(plan, resolutions: resolutions)
// outcome.results: one result per entry. outcome.stateError is set when the
// files were handled but the exchange state could not be saved.
// outcome.wasCancelled: the task was cancelled; files not reached are
// .cancelled, and the ones handled before are recorded.

// Import (or keepSidecar results from an export)
let importPlan = try await engine.planImport(folder: catalogFolder, items: items)
let imported = await engine.apply(importPlan, resolutions: resolutions)
// store each .importValue rating in the app (even if imported.stateError is set), then:
try await engine.recordImported(imported.results, in: importPlan)

// Copy handoff
let sidecars = engine.existingSidecarNames(for: rawFileNames, in: catalogFolder)
```
