# Changelog

## 1.0.0 — 2026-12-04

- Read sidecars that declare namespaces in single quotes, as ExifTool writes them. ImageIO returns nothing for them, so they read as empty and unrated; the reader now retries on a copy with those declarations in double quotes. The file itself is not changed. Add a real ExifTool 13.65 sidecar as a fixture, with tests for reading, patching, rejecting, clearing and an import-export round trip.
- Add a real DxO PhotoLab sidecar after an in-place export by XMPSidecarKit as a fixture, with tests that it reads as 5 stars, differs from the DxO original only in the rating and the inserted date, takes a second edit without duplicating the date, and imports into an unrated app.
- Progress and cancellation for plan and apply. `planExport`, `planImport` and `apply` take an optional `progress` handler, called with an `XMPExchangeProgress` after each file. Cancelling the task makes planning throw `CancellationError`; `apply` stops between files, reports the rest as the new `Outcome.cancelled` (`XMPApplyOutcome.wasCancelled`), and records the files it handled.
- Add reconstructed Lightroom Classic, Capture One and darktable sidecars as fixtures, written to each editor's layout and marked as not real exports, with tests for reading, minimal patching and a darktable `appendExtension` round trip.
- Add the first real editor sidecar as a fixture (DxO PhotoLab, rating as an element) with tests for reading, patching, rejecting and clearing it, and a full export-edit-import round trip.
- Unrating in the app reaches the sidecar: when the file was rated at the last exchange and the rating is then cleared in the app, export plans the new `clearSidecarRating` action and writes `xmp:Rating="0"`. With no earlier exchange, an unrated app value is still `skipped(.noAppDecision)`.
- Fixes from the pre-release review:
  - Insert a missing rating only into an `rdf:Description` that binds the XMP prefix itself. `xmlns:xmpMM` no longer counts as a declaration of `xmp`.
  - A symbolic link or folder with a sidecar's name plans as `failed(.unreadableSidecar)`. Before, it was planned as a new sidecar and then failed as `staleSidecar` on every retry.
  - `apply` returns `XMPApplyOutcome`: the results, plus `stateError` when the state could not be saved. It no longer throws, so `importValue`s are never lost behind a generic `catch`, and it no longer loads the state before applying.
  - `JSONFileExchangeStateStore` reads its file on every call and holds an advisory lock on `<name>.lock` for every read and read-merge-write, so other instances, processes, restored backups and manual edits are never overwritten.
  - In a damaged state file, a record that cannot be decoded is dropped and counted in `droppedRecordCount`; the rest is kept. A file that is not a state file is moved to `<name>.corrupt-<date>-<id>` and the store starts empty (`quarantinedFileURL` says where), instead of failing every plan. A missing `version` reads as 1; a newer one is refused and left untouched.
  - A plan entry's sidecar name must have the `.xmp` extension, so a forged entry cannot target an original; a forged or empty name fails with the new `XMPExchangeError.invalidSidecarName`. `SidecarNaming.sidecarURL(for:in:)` returns `nil` for a name that is not a single path component.
  - A file name given twice is planned once (the first item wins) and carries the new `Notice.repeatedItemsIgnored`, instead of planning as sharing a sidecar with itself.
  - Import reads a sidecar through a symbolic link to a regular file. Export still refuses links.
  - `SidecarLocator.existingSidecarName` takes `formats` and returns `nil` for formats that do not use a sidecar.
  - State is saved through the new `XMPExchangeStateStore.merge(_:folder:)`. `JSONFileExchangeStateStore` merges without suspending, so a concurrent `apply` and `recordImported` on one folder no longer lose each other's records. Other stores get a default load-merge-save implementation.
  - Decoding an `XMPRating` refuses values outside `-1...5`. The `{"value": 3}` shape is unchanged.
  - File and sidecar names must be single path components. Planning fails for names such as `../x/IMG.ARW`, and applying fails for a forged plan entry, so nothing is written outside the folder.
  - A failed write of the temporary file no longer leaves it behind.
  - The plan list offers "Keep app" only on export plans.
  - Inserted attributes and elements use CRLF line breaks in CRLF files.
  - `XMPRating(xmpText:)` refuses hex and exponent forms such as `"0x3"` and `"3e0"`.
- New sidecars name the toolkit as `XMPSidecarKit 1.0.0` in `x:xmptk` (was `0.1`).
- Implement step 3: `apply` writes export plans (create or patch, verify, atomic swap) and returns import values; `recordImported` records them after the host stores them. A sidecar changed since planning fails with `staleSidecar` and is left untouched. Conflicts follow the given resolutions; `keepApp` with an unrated app value writes `0` on export and does nothing on import. Exchange state is saved once per apply, only for written and agreed files. Remove `XMPExchangeError.notImplemented`.
- Implement step 2: `planExport` and `planImport` read each sidecar and the exchange state and decide create, update, import, unchanged, conflict or skip per file, following the design's change-detection table. A rating of 0 counts as unrated; a deleted sidecar never clears an app rating; unsupported ratings and forms are skipped in both directions; malformed or unreadable sidecars fail with a reason; the Windows rating notice is shown only when RawCull would write the file.
- Implement step 1: read sidecars with ImageIO by namespace; scan the text for the rating and metadata date under any prefix, refusing duplicated and nested forms; patch only those values or insert them into the right `rdf:Description`; create minimal sidecars without a packet wrapper; verify every result by reading it back and comparing all other properties. Treat well-formed XMP without properties as an empty sidecar.
- Align with the design after the Adobe XMP Toolkit comparison: `SidecarFormatPolicy` (proprietary RAW only), `SidecarAssigner` for RAW+JPEG pairs, case-insensitive and format-aware `SidecarLocator`, `XMPNamespace`, XMP date formatting, new skip reasons (`unsupportedRating`, `embeddedXMPFormat`, `sidecarSharedWith`, `unsupportedXMPForm`), plan-entry notices, and reader and patcher stubs.
- Scaffold the package: rating values, sidecar naming, sidecar lookup for copy lists, exchange-state store, plan and result types, optional SwiftUI plan list.
