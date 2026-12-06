# Last Track brand

Last Track looks like a Mac app and nothing else: the system's glass, SF Pro, SF Symbols, plain rows and standard controls, with one colour to say "pay attention". The mark is three rising bars, the level bars of the panel's activity rows, and the last, tallest bar is orange: the last track.

![The app icon at 16 to 512 px on light and dark backgrounds](icon-sizes.png)

## Files

| File | What it is |
|---|---|
| `app-icon-1024.png` | The 1024 px master of the classic app icon |
| `icon-sizes.png` | The icon at 16, 32, 64, 128, 256 and 512 px on light and dark, as drawn for each size |
| `wordmark-ink.svg` | "Last Track" in dark ink, for light backgrounds. Outlined paths, no font needed |
| `wordmark-light.svg` | The same in light print, for dark backgrounds |
| `../images/banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800) |
| `../images/social-preview.png` | GitHub social preview, 1280 x 640 |
| `../../Assets/AppIcon.icon` | The layered Liquid Glass icon document; `scripts/build-app.sh` compiles it into the bundle |
| `../../Assets/AppIcon.icns` | The classic icon for macOS 14 and 15, copied into the bundle by the same script |

Everything above is generated; the sources are in `Assets/src` (see "Regenerate").

## Colours

The app itself uses the system's colours, so it follows Light, Dark and the accent settings. The brand adds only these:

| Name | Value | Use |
|---|---|---|
| night | `#131A33` | The bottom of the icon's ground |
| indigo | `#3B4A7A` | The top of the icon's ground |
| white | `#FFFFFF` | The first two bars of the icon |
| orange | `#FF9F0A` | The last bar of the icon; in the app the system orange, for caution only: armed, countdown, waiting, warnings |
| ink | `#181B1F` | The dark wordmark, and printed text on light |
| print | `#F2F5F4` | The light wordmark, and printed text on dark |

In the app, a green dot means an agent is working and orange pause bars mean a session is waiting for you. The orange deepens in Light mode and under Increase Contrast so that small orange words stay readable, and the Cancel button of the countdown uses a deeper fill orange that carries white text.

## The mark and the icon

Three upright bars with fully rounded ends, standing on one baseline and rising from left to right: two white, the last orange, on a ground that runs from indigo at the top to night at the bottom. It is drawn by `Assets/src/icon.py`, which writes plain SVG; Chrome rasterises it and `iconutil` builds the `.icns`.

On the 1024 px canvas the bars are 134 wide with 67 between them and 307, 471 and 655 tall, on a baseline at 840, so the group is centred both ways. The classic icon sits in Apple's macOS grid: a rounded square of 824 px, centred, corner radius 185.4, with a soft shadow below and a faint rim.

macOS 26 reads the layered document in `Assets/AppIcon.icon` instead: the ground is the fill gradient, and the bars are two glass layers, the white ones and the orange one, in a single group with specular light and a little translucency. The script writes the document and `scripts/build-app.sh` compiles it into `Assets.car`.

Sizes 128 and up are the master scaled into the grid. The 16, 32 and 64 px icons have their own drawings: the square fills more of the canvas and every bar, gap and baseline falls on a whole pixel, so they stay crisp. At 16 px the bar ends are only eased, since a fully round end on a 2 px bar is a blurred row. `icon-sizes.png` shows the result on light and dark; look at it again after any change to `icon.py`.

## Wordmark

"Last Track" in Michroma Regular, kerned by HarfBuzz and outlined by fontTools. The viewBox is the tight box around the letters, 100 units for the capital height. Keep one capital height of empty space on every side, and do not set it smaller than 120 px wide on screen.

Michroma is under the SIL Open Font License 1.1; its licence text is in `Assets/fonts/Michroma`. The wordmark SVGs hold outlines, not the font, and the banner images are renders, so the font is only needed to regenerate them. The app bundles no font at all: it is set in the system face, SF Pro. The artwork (icon, wordmark, banner) is covered by the same MIT licence as the code. If you fork the project and change what it does, please give your fork its own name and icon.

## The pages

The banner and the social preview carry the icon, the wordmark and one plain sentence taken from the README. They are rendered by Chrome from `Assets/src/banner.html` and `social.html`; the sentence is kept in step with the README by hand.

## Do and do not

1. Do use the wordmark in ink on light backgrounds and in light print on dark ones.
2. Do use orange only for caution: armed, countdown, waiting, warnings. It is the last bar of the icon for the same reason.
3. Do use the 16, 32 and 64 px drawings at those sizes; never scale the 1024 px icon down.
4. Do let the system draw controls, materials and type; add nothing it already provides.
5. Do not recolour the icon, rotate it, add a border or put it inside another shape.
6. Do not stretch the wordmark or set it in another face.
7. Do not put vendor logos, product names or screenshots of other tools in brand images; sample agent names stay generic.
8. Do not claim in a banner or image what the app cannot do; one plain sentence, taken from the README.
9. Do not add glow, gradients or shadows to the wordmark.

## Regenerate

```sh
scripts/make-brand.sh          # redraw everything
scripts/make-brand.sh --check  # redraw, then fail if a tracked output changed
```

Needs macOS, Google Chrome (set `CHROME` for another path), python3, and network access the first time: it installs two pinned packages (fonttools, uharfbuzz) into `build/brand-venv` for the wordmark outlines. The icon uses only the standard library, and the banner, the social preview and the check sheet only Chrome. Nothing is hand-made: the committed sources are in `Assets/src` (`icon.py`, `wordmark.py`, `banner.html`, `social.html`, `icon-sheet.html` and the files they load).

The README screenshots are a separate job, captured on screen from the built app: `make app`, then `make screenshots` (see [../images/README.md](../images/README.md)).

To change the sample text on the banner, edit `banner.html` and `social.html`; keep the sentence in step with the README.
