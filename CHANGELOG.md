# Changelog

## 1.0.0 — 2026-12-04

- Fixes from the pre-release review:
  - Insert a missing rating only into an `rdf:Description` that binds the XMP prefix itself. `xmlns:xmpMM` no longer counts as a declaration of `xmp`.
  - A symbolic link or folder with a sidecar's name plans as `failed(.unreadableSidecar)`. Before, it was planned as a new sidecar and then failed as `staleSidecar` on every retry.
  - `apply` throws the new `XMPStateSaveError` if the state cannot be saved. The error carries the results, so `importValue`s are not lost. If the state cannot be loaded, `apply` still fails before writing anything.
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
