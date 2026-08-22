# OCR-A icon source

`OCRA.ttf` is John Sauter's public-domain OCR-A font, release 1.0. It is used
only by `scripts/generate-icons.swift`; the font is not bundled into SomaBar.

- Project: https://sourceforge.net/projects/ocr-a-font/
- Release files: https://sourceforge.net/projects/ocr-a-font/files/OCR-A/1.0/
- SHA-256: `a0f58809705d54108fe41409bae70fbb8315a64e989aaf2afa04d5cfbb94f54e`

The generated artwork is a lowercase OCR-A `s`. It does not contain a copied
SomaFM logo or application-icon bitmap.

From the repository root:

```sh
scripts/generate-icons.swift          # regenerate the asset catalogs
scripts/generate-icons.swift --check  # verify committed assets are current
```
