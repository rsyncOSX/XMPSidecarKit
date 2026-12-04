# Changelog

## Unreleased

- Implement step 2: `planExport` and `planImport` read each sidecar and the exchange state and decide create, update, import, unchanged, conflict or skip per file, following the design's change-detection table. A rating of 0 counts as unrated; a deleted sidecar never clears an app rating; unsupported ratings and forms are skipped in both directions; malformed or unreadable sidecars fail with a reason; the Windows rating notice is shown only when RawCull would write the file.
- Implement step 1: read sidecars with ImageIO by namespace; scan the text for the rating and metadata date under any prefix, refusing duplicated and nested forms; patch only those values or insert them into the right `rdf:Description`; create minimal sidecars without a packet wrapper; verify every result by reading it back and comparing all other properties. Treat well-formed XMP without properties as an empty sidecar.
- Align with the design after the Adobe XMP Toolkit comparison: `SidecarFormatPolicy` (proprietary RAW only), `SidecarAssigner` for RAW+JPEG pairs, case-insensitive and format-aware `SidecarLocator`, `XMPNamespace`, XMP date formatting, new skip reasons (`unsupportedRating`, `embeddedXMPFormat`, `sidecarSharedWith`, `unsupportedXMPForm`), plan-entry notices, and reader and patcher stubs.
- Scaffold the package: rating values, sidecar naming, sidecar lookup for copy lists, exchange-state store, plan and result types, optional SwiftUI plan list.
- Exchange planning, XMP merge and apply are stubs.
