# Changelog

## Unreleased

- Align with the design after the Adobe XMP Toolkit comparison: `SidecarFormatPolicy` (proprietary RAW only), `SidecarAssigner` for RAW+JPEG pairs, case-insensitive and format-aware `SidecarLocator`, `XMPNamespace`, XMP date formatting, new skip reasons (`unsupportedRating`, `embeddedXMPFormat`, `sidecarSharedWith`, `unsupportedXMPForm`), plan-entry notices, and reader and patcher stubs.
- Scaffold the package: rating values, sidecar naming, sidecar lookup for copy lists, exchange-state store, plan and result types, optional SwiftUI plan list.
- Exchange planning, XMP merge and apply are stubs.
