# Fixtures

These sidecars are **synthetic**, written by hand to cover the XMP forms the
reader and text patch must handle:

| File | Case |
| --- | --- |
| `rating-attribute.xmp` | Rating as attribute, with packet wrapper, develop settings and keywords |
| `rating-element.xmp` | Rating as element (reject), with a label |
| `no-rating.xmp` | XMP namespace not declared, no rating |
| `xap-prefix.xmp` | XMP namespace bound to the old `xap:` prefix |
| `rating-decimal.xmp` | `"2.5"`: valid XMP real, not a RawCull value |
| `rating-resource-form.xmp` | Rating in `rdf:parseType="Resource"` form |
| `rating-duplicated.xmp` | Two ratings in two `rdf:Description` blocks |
| `microsoft-photo-rating.xmp` | Also has `MicrosoftPhoto:Rating` |
| `utf8-bom.xmp` | UTF-8 with a byte-order mark, no packet wrapper |
| `malformed.xmp` | Not well-formed XML |

## Editor sidecars

These are real files, kept byte for byte except where noted, named `<editor>-<case>.xmp`.

| File | Editor | Case |
| --- | --- | --- |
| `dxo-photolab-rating-element-0.xmp` | DxO PhotoLab, XMP Core 5.5.0 (2023; exact PhotoLab version not recorded) | Rating `0` as an element, packet wrapper without padding or a final line break, keywords in `dc:subject` and `lr:hierarchicalSubject`, a blank `dc:description` |
| `dxo-photolab-kit-edited-5.xmp` | DxO PhotoLab, then XMPSidecarKit 1.0.0 | The same DxO layout after RawCull exported 5 stars in place: `xmp:Rating` changed from `0` to `5` and an `xmp:MetadataDate` element inserted after it; nothing else touched |
| `exiftool-13.65-rating-element-4.xmp` | ExifTool 13.65, with Lightroom (`crs:`) develop settings; not a Lightroom export | One `rdf:Description` per namespace with the rating in the third; `xmp:Rating` `4` and `xmp:Label` as elements; single-quoted attributes and namespace declarations; packet wrapper with the byte-order mark inside `begin`, no padding and no final line break |
| `adobe-bridge-rating-attribute-5.xmp` | Adobe Bridge with Camera Raw 19.0, Adobe XMP Core 7.0 (2026) | No packet wrapper; one `rdf:Description` with everything simple as attributes, including `xmp:Rating` `5`, an existing `xmp:MetadataDate` and Bridge's label name `xmp:Label="Approved"` (with `photoshop:LabelColor="green"`); `xmpMM:History` sequence, `exif:Flash` struct; final line break. The camera serial number in `aux:SerialNumber` is replaced with `00000000`, same length; nothing else is changed |

They hold keywords, develop settings and capture times, and nothing personal.

## Reconstructed editor sidecars

None of these editors was at hand, so these files were **written by hand**
to follow each editor's published sidecar layout. They are not exports and
may differ from real files in details (attribute order, padding, toolkit
strings). Replace each with a real export when one is available, and keep
the tests.

| File | Editor | Layout |
| --- | --- | --- |
| `lightroom-classic-reconstructed.xmp` | Lightroom Classic 14 | No packet wrapper; everything simple as attributes, including `xmp:Rating`, `xmp:Label` and an existing `xmp:MetadataDate`; `crs:` develop settings; `xmpMM:History` and `crs:ToneCurvePV2012` sequences; keywords |
| `capture-one-reconstructed.xmp` | Capture One 16 | Packet wrapper with whitespace padding; properties as elements, including `xmp:Rating` and `xmp:Label`; an empty `Iptc4xmpCore:Location` |
| `darktable-reconstructed.ARW.xmp` | darktable 5 | Named `<original>.xmp` (`appendExtension`); XML declaration, no packet wrapper; `xmp:Rating` as an attribute; `darktable:history` sequence of `rdf:li` with attributes |

The Adobe Bridge sidecar above is written by the same Adobe XMP Core 7.0 as
Lightroom Classic. Its toolkit string, namespace and attribute indentation,
single `rdf:Description` and missing packet wrapper match
`lightroom-classic-reconstructed.xmp`, which supports that reconstruction.

Still to do: real exports from Lightroom Classic, Capture One and darktable,
with any personal metadata removed, to replace the reconstructed files.
