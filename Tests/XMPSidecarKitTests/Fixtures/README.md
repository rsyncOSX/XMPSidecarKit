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

Still to do: add real sidecars exported by Lightroom Classic, Capture One and
darktable, named `<editor>-<version>-<case>.xmp`, with any personal metadata
removed. Until then, editor compatibility is covered only by these synthetic
files.
