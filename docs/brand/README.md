# Last Track brand

Last Track looks like the front panel of a mid-2000s mini hi-fi: brushed aluminium, a smoked blue-green vacuum-fluorescent display, slide switches with pilot lamps. Each working agent is a track with its own running clock, and the two switches are the SLEEP and AUTO STANDBY of a stereo that powers itself down after the last track. The direction is called "Auto Standby".

![The app icon at 16 to 512 px on light and dark backgrounds](icon-sizes.png)

## Files

| File | What it is |
|---|---|
| `app-icon-1024.png` | The 1024 px master of the app icon |
| `icon-sizes.png` | The icon at 16, 32, 64, 128, 256 and 512 px on light and dark, as drawn for each size |
| `wordmark-ink.svg` | "Last Track" in dark ink, for light backgrounds. Outlined paths, no font needed |
| `wordmark-light.svg` | The same in light print, for dark backgrounds |
| `../images/banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800) |
| `../images/social-preview.png` | GitHub social preview, 1280 x 640 |
| `../../Assets/AppIcon.icns` | The icon as macOS wants it; `scripts/build-app.sh` copies it into the bundle |

Everything above is generated; the sources are in `Assets/src` (see "Regenerate").

## Colours

| Name | Value | Use |
|---|---|---|
| smoke | `#04100F` | The smoked glass of the display |
| vfd | `#5BF2D4` | Lit segments, legends, the display's own colour |
| vfd-hot | `#A6FBE9` | Display text |
| vfd-core | `#D4FFF6` | Headlines on the display, the heart of a lit lamp |
| ghost | vfd at 10 to 13 % | Unlit segments and dots, always visible, like a real tube |
| amber | `#FFB340` | Only "armed" or "waiting for you" |
| alu | `#C4C8CC` | The faceplate (light end `#EDEFF1`, dark end `#8E949A`) |
| graphite | `#2A2D31` | The faceplate in its dark finish |
| ink | `#181B1F` | Printed text on aluminium, the dark wordmark |
| print | `#F2F5F4` | Printed text on dark, the light wordmark |
| pilot lamp | `#B9FFF0` | The lit lamp and the lit dots of the icon |

Contrast: vfd on smoke 13.9:1, ink on alu 10.3:1, print on the control strip (`#1D1F22`) 15.1:1, grey print (`#A3ACB0`) on the strip 7.1:1. The display looks the same in Light and Dark mode, since a lit tube does not care about the room.

## Faces and licences

| Face | Used for | Licence | Files |
|---|---|---|---|
| Michroma | The printed wordmark and headings | SIL Open Font License 1.1 | `Assets/fonts/Michroma` |
| Doto | Dot-matrix text on the display (variable, with the ROND axis at 100) | SIL Open Font License 1.1 | `Assets/fonts/Doto` |
| Barlow Semi Condensed (SemiBold) | Legends, switch print, the sentence on the banner | SIL Open Font License 1.1 | `Assets/fonts/BarlowSemiCondensed` |

Each folder carries the licence text of its font. The wordmark SVGs hold outlines, not the font, and the banner images are renders; the fonts are only needed to regenerate them. The seven-segment digits, the level bars, the switches and the plate are drawn, with no font. The artwork (icon, wordmark, banner) is covered by the same MIT licence as the code. If you fork the project and change what it does, please give your fork its own name and icon.

## The icon

One object: a smoked window of lit level dots over a slide switch thrown to ON, its pilot lamp lit, on a brushed aluminium plate. It is drawn by `Assets/src/icon.py`, which writes plain SVG; Chrome rasterises it and `iconutil` builds the `.icns`.

Construction, in the units of the design board (the plate is 216 x 216, scaled to 824 x 824 on the 1024 px canvas, which leaves macOS's 100 px margin for the shadow):

- Plate: corner radius 50, vertical gradient `#F3F4F6` to `#A9AFB5`, faint horizontal brushed lines, a soft diagonal sheen, a 1.5 white edge, a drop shadow 4 down.
- Window: 176 x 114, radius 16, smoked glass gradient, 2 black rim, a glass reflection across the top and a hairline on the lower edge.
- Dots: a grid of 21 x 12 at a pitch of 8 with radius 2.7. Six bars two dots wide with one dot between them, 3, 6, 9, 5, 8 and 4 dots high, lit in `#B9FFF0` with a cyan glow. Unlit dots are vfd at 10 %.
- Switch: a 132 x 26 slot with a groove, a 46 x 40 aluminium knob with three grip ridges at the right-hand end, and a pilot lamp of radius 5 at the left, glowing.

Each size is drawn on purpose, not scaled down. A dot grid turns to grey mud under about 4 px a dot, so there are three levels of detail:

| Pixels | What changes |
|---|---|
| 256, 512, 1024 | The full drawing above |
| 128 | 14 x 8 dots at a pitch of 12, five bars, ridges a little heavier |
| 64 | Dots replaced by stacked blocks (five bars, six rows) |
| 32 | Four bars of blocks, no sheen, no ridges, a bigger lamp, the plate fills 90 % of the canvas |
| 16 | Four plain bars, a plain slot, plate at 94 % of the canvas |

`icon-sizes.png` shows the result on light and dark; look at it again after any change to `icon.py`.

## Wordmark

"Last Track" in Michroma Regular, kerned by HarfBuzz, outlined by fontTools. The viewBox is the tight box around the letters, 100 units for the capital height. Keep one capital height of empty space on every side, and do not set it smaller than 120 px wide on screen.

The display's own title face is Doto, in the lit colour on smoke; that dot-matrix form belongs on a display, never on a printed surface.

## Do and do not

1. Do use the printed wordmark (Michroma) on aluminium, paper and plain backgrounds, ink on light and light print on dark.
2. Do keep the display, its cyan and its amber the same in every mode.
3. Do use amber only for armed or waiting.
4. Do draw lit dots and segments over visible ghost dots.
5. Do use the 16, 32 and 64 px drawings at those sizes; never scale the 1024 px icon down.
6. Do not recolour the icon, rotate it, add a border or put it inside another shape.
7. Do not stretch the wordmark or set it in any other face.
8. Do not put vendor logos, product names or screenshots of other tools in brand images; sample agent names stay generic.
9. Do not claim in a banner or image what the app cannot do; one plain sentence, taken from the README.
10. Do not use the dot-matrix title face for print, and do not add glow to the printed wordmark.

## Regenerate

```sh
scripts/make-brand.sh          # redraw everything
scripts/make-brand.sh --check  # redraw, then fail if a tracked output changed
```

Needs macOS, Google Chrome (set `CHROME` for another path), python3, and network access the first time: it installs two pinned packages (fonttools, uharfbuzz) into `build/brand-venv` for the wordmark outlines. The icon, banner and social preview use only the standard library and Chrome. Nothing is hand-made: the committed sources are `Assets/src/icon.py`, `wordmark.py`, `banner.html`, `social.html`, `icon-sheet.html`, `brand.css` and `display.js`.

To change the sample text on the banner, edit `banner.html` and `social.html`; keep the sentence in step with the README.
