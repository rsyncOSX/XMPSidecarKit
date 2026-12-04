# XMPSidecarKit

Exchange star ratings and reject state between a macOS photo app and editors
through XMP sidecar files beside the originals. The host keeps ownership of its
rating store, file access and presentation.

**Requirements:** Swift 6.2+, macOS 26+. **Status:** scaffold, unreleased API.
MIT licensed. No external package dependencies.

Design: [XMPSidecarKit Design](https://techrawcull.netlify.app/docs/packages/xmpsidecarkit/)
in the RawCull technical documentation.

## Products

| Import | Responsibility |
| --- | --- |
| `XMPSidecarKit` | Ratings, sidecar naming, exchange planning, XMP merge, atomic writes, exchange-state store |
| `XMPSidecarUI` | Optional SwiftUI list of plan entries with per-file conflict choice |

## What it does and does not do

- Changes only `xmp:Rating` and keeps every other XMP node, namespace and the
  `<?xpacket?>` wrapper.
- Detects changes on both sides against the last exchange, never by timestamp.
  Conflicts are reported for the user to resolve.
- Never writes into RAW files, never creates a sidecar for a file without a
  decision, and never resolves security-scoped bookmarks.
- Works in XMP values only (`-1` reject, `0` unrated, `1...5` stars). Host
  meanings such as a "keeper" state are mapped by the host.

## Status

| Piece | State |
| --- | --- |
| `XMPRating`, `SidecarNaming`, `SidecarLocator` | Implemented, tested |
| `JSONFileExchangeStateStore` | Implemented, tested |
| Plan, entry and result types | Defined |
| `XMPSidecarUI.XMPExchangePlanList` | Defined |
| XMP read and merge | To do |
| `planExport`, `planImport`, `apply`, `recordImported` | Stubs throwing `notImplemented` |

Test fixtures are synthetic until real editor sidecars are added; see
`Tests/XMPSidecarKitTests/Fixtures/README.md`.

## Usage sketch

```swift
import XMPSidecarKit

let engine = XMPExchangeEngine(
    naming: .replaceExtension,
    store: JSONFileExchangeStateStore(fileURL: stateURL),
)
let plan = try await engine.planExport(folder: catalogFolder, items: items)
// show plan, collect conflict resolutions
let results = try await engine.apply(plan, resolutions: resolutions)
```
