# Lean Memo branding

Lean Memo uses the Lean family’s CRT enclosure in violet. Its Spoken note glyph pairs an opening quote with two transcript lines. Amber is reserved for Paused and red for active capture cues.

| Use | Path |
| --- | --- |
| App icon, classic and layered | `approved/crt-family/lean-memo/LeanMemo.icns`, `AppIcon.iconset/`, and `LeanMemo.icon/` |
| 1024 px sRGB master | `approved/crt-family/lean-memo/app-icon-1024.png` |
| Logos and outlined wordmarks | `approved/crt-family/lean-memo/logo-mark.svg`, `wordmark-on-light.svg`, `wordmark-on-dark.svg`, and their `@2x.png` versions |
| Flat symbol | `approved/crt-family/lean-memo/symbol.svg`, `symbol-monochrome.svg`, and `safari-pinned-tab.svg` |
| Web previews and metadata | `approved/crt-family/lean-memo/favicon*`, `apple-touch-icon.png`, `site.webmanifest`, and `icon-*.png` |
| Menu-bar states | `approved/menubar/` |
| DMG, social, Polar, and avatar artwork | `approved/distribution/` |
| Onboarding illustrations | `approved/onboarding/` |
| Light and dark color tokens | `tokens.json` |

The CRT is raster artwork. Wordmark lettering, flat symbols, menu-bar icons and onboarding illustrations are vector paths. The wordmarks and logo mark embed the raster CRT. The wordmark files contain outlined lettering so they work independently of the installed fonts.

## Menu-bar artwork

- Every SVG and PDF uses an 18 × 18 pt canvas. Idle, Detected, Processing, Attention and Disabled use black with alpha for template rendering.
- Detected includes the countdown ring and glyph. The separate `detected-ring` and `detected-glyph` exports support independent ring animation.
- Recording, Paused and Muted use color. The canonical files are for light surfaces. The `-on-dark` alternates use the dark state tokens and white ink for Muted. Muted’s hollow red dot indicates that call audio is still captured.
- `processing-1` through `processing-6` are the animation frames. Use `processing` for Reduce Motion.

## Verify or regenerate

Checked-in exports are ready to use. The verifier uses only Python 3.9 or later.

```sh
python3 branding/verify-assets.py
```

To regenerate the derived exports on macOS, use ImageMagick and the system `iconutil`. The checked-in outlined wordmark is the source for regular regeneration. Run the Swift command only to recreate the lettering paths with Core Text.

```sh
swift branding/wordmark-paths.swift branding/sources
python3 branding/build-assets.py
python3 branding/verify-assets.py
```

The build produces size exports, wordmarks, status SVGs and vector PDFs, distribution PNGs, and `manifest.json`. The editable Icon Composer bundle and onboarding SVGs are originals. Every approved file is listed by SHA-256 and byte count in the manifest.

See [TRADEMARKS.md](../TRADEMARKS.md) for the name and artwork policy.
