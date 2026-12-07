# Last Track brand

Last Track looks like a Mac app and nothing else: the system's glass, the system font, SF Symbols, plain rows and standard controls, with one colour to say "pay attention". The mark is three rising bars, the level bars of the panel's activity rows, and the last, tallest bar is orange: the last track.

![The app icon at 16 to 512 px on light and dark backgrounds](icon-sizes.png)

## Files

| File | What it is |
|---|---|
| `app-icon-1024.png` | The 1024 px master of the classic app icon |
| `icon-sizes.png` | The check sheet: the icon at 16, 32, 64, 128, 256 and 512 px on light (`#F5F5F7`) and dark (`#1D1D1F`), as drawn for each size; 1240 x 1160, labelled in Inter |
| `wordmark-ink.svg` | "Last Track" in ink `#1D1D1F`, for light backgrounds. Outlined paths, no font needed |
| `wordmark-light.svg` | The same paths in paper `#F5F5F7`, for dark backgrounds |
| `../images/banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800) |
| `../images/social-preview.png` | GitHub social preview, 1280 x 640 |
| `../../Assets/AppIcon.icon` | The layered Liquid Glass icon document; `scripts/build-app.sh` compiles it into the bundle |
| `../../Assets/AppIcon.icns` | The classic icon for macOS 14 and 15, copied into the bundle by the same script |

Everything above is generated; the sources are in `Assets/src` (see "Regenerate").

## Colours

The app itself uses the system's colours, so it follows Light, Dark and the accent settings. The brand adds only these:

| Name | Value | Use |
|---|---|---|
| night | `#131A33` | The bottom of the icon's ground, and the deep end of the banner field |
| indigo | `#3B4A7A` | The top of the icon's ground, and the body of the banner field |
| white | `#FFFFFF` | The first two bars of the icon, and the marks on the banner and social preview |
| orange | `#FF9F0A` | The last bar of the icon and the badge on the banner card; in the app the system orange, for caution only: armed, countdown, waiting, warnings |
| ink | `#1D1D1F` | The dark wordmark, and text on light backgrounds |
| paper | `#F5F5F7` | The light wordmark, and text on dark backgrounds |

Green `#30D158` is the working mark: the dot in front of an agent that is working, on the banner card as in the app. The tokens live as CSS variables in `Assets/src/brand.css`; `wordmark.py` holds the two wordmark colours.

In the app, a green dot means an agent is working and orange pause bars mean a session is waiting for you. The orange deepens in Light mode and under Increase Contrast so that small orange words stay readable, and the Cancel button of the countdown uses a deeper fill orange that carries white text.

## The mark and the icon

Three upright bars with fully rounded ends, standing on one baseline and rising from left to right: two white, the last orange, on a ground that runs from indigo at the top to night at the bottom. It is drawn by `Assets/src/icon.py`, which writes plain SVG; Chrome rasterises it and `iconutil` builds the `.icns`.

On the 1024 px canvas the bars are 134 wide with 67 between them and 307, 471 and 655 tall, on a baseline at 840, so the group is centred both ways. The classic icon sits in Apple's macOS grid: a rounded square of 824 px, centred, corner radius 185.4, with a soft shadow below and a faint rim.

macOS 26 reads the layered document in `Assets/AppIcon.icon` instead: the ground is the fill gradient, and the bars are two glass layers, the white ones and the orange one, in a single group with specular light and a little translucency. The script writes the document and `scripts/build-app.sh` compiles it into `Assets.car`.

Sizes 128 and up are the master scaled into the grid. The 16, 32 and 64 px icons have their own drawings: the square fills more of the canvas and every bar, gap and baseline falls on a whole pixel, so they stay crisp. At 16 px the bar ends are only eased, since a fully round end on a 2 px bar is a blurred row. `icon-sizes.png` shows the result on light and dark; look at it again after any change to `icon.py`.

## Wordmark

"Last Track" in Inter semibold (weight 600) at the display optical size (32), shaped by HarfBuzz with kerning and ligatures, tracked 0.012 em tighter after each glyph and outlined by fontTools (`Assets/src/wordmark.py`). The viewBox is the tight box around the letters, 622.94 x 101.68 units, scaled so the capital height is 100 units; the baseline is at y = 100 and the round letters overshoot it by about one unit. Keep one capital height (100 units) of empty space on every side, and do not set it smaller than 120 px wide on screen.

## Faces and licences

Inter is the brand face, used for the wordmark and for the text on the banner, the social preview and the check sheet; the pages name it with `Helvetica Neue, Arial, sans-serif` as fallbacks. It is under the SIL Open Font License 1.1, Copyright 2020 The Inter Project Authors ([github.com/rsms/inter](https://github.com/rsms/inter)). The variable upright file (`Inter-Variable.ttf`, axes opsz 14 to 32 and wght 100 to 900) and the licence text (`OFL.txt`) are in `Assets/fonts/Inter`. It comes from the `ofl/inter` folder of the google/fonts repository.

Nothing under `Assets/fonts` ships in the app, which bundles no font at all and is set in the system face. The wordmark SVGs hold outlines, not the font, and the banner images are renders, so the font is only needed to regenerate them. The artwork (icon, wordmark, banner) is covered by the same MIT licence as the code. If you fork the project and change what it does, please give your fork its own name and icon.

## The pages

The banner and the social preview are drawn alike: a soft gradient field that runs from indigo to night at the bottom left, with a cooler lift at the top right and a warm orange corner at the bottom right, and no images.

On the left, the app icon, the light wordmark centred on the icon's visible square, and one sentence, a short form of the README's opening line: "Keeps your Mac awake while coding agents work, and can shut it down after the last one finishes." On the right, one frosted-glass card (a translucent fill, a blur of what lies behind, a one-pixel light rim and a soft shadow) that shows the panel with sample data: the headline "3 agents at work" with three small white activity bars, an orange "Shutdown" badge, and three session rows. "Refactor billing" and "Write docs" have a green dot and run for 1 h 04 and 12 min; "Fix flaky tests" has orange pause bars, "waiting for you" in orange, and 3 min. The words and the times are those of the app (`English.swift`, `ElapsedFormatter`), and a test checks that they stay equal.

The banner card is 480 px wide at a 20 px base size, the social card 552 px at 25 px. Both are rendered by Chrome from `Assets/src/banner.html` and `social.html`, which share `Assets/src/brand.css`; the sentence is written in both pages and pinned by a test, so change it in the three places together.

## Do and do not

1. Do use the wordmark in ink on light backgrounds and in light print on dark ones.
2. Do use orange only for caution: armed, countdown, waiting, warnings. It is the last bar of the icon for the same reason.
3. Do use the 16, 32 and 64 px drawings at those sizes; never scale the 1024 px icon down.
4. Do let the system draw controls, materials and type in the app; add nothing it already provides.
5. Do not recolour the icon, rotate it, add a border or put it inside another shape.
6. Do not stretch the wordmark or set it in another face; the wordmark is Inter semibold, outlined.
7. Do not put vendor logos, product names or screenshots of other tools in brand images; sample agent names stay generic.
8. Do not claim in a banner or image what the app cannot do; one plain sentence that says what the README's opening line says.
9. Do not add glow, gradients or shadows to the wordmark.

## Regenerate

```sh
scripts/make-brand.sh          # redraw everything
scripts/make-brand.sh --check  # redraw, then fail if a tracked output changed
```

Needs macOS, Google Chrome (set `CHROME` for another path), python3, and network access the first time: it installs two pinned packages (fonttools 4.60.2, uharfbuzz 0.51.7) into `build/brand-venv` for the wordmark outlines. The icon uses only the standard library, and the banner, the social preview and the check sheet only Chrome. The steps run in order: wordmark, icon, banner and social preview, then a refusal of any output that contains the home folder or the user name. Nothing is hand-made: the committed sources are in `Assets/src` (`icon.py`, `wordmark.py`, `banner.html`, `social.html`, `icon-sheet.html` and the files they load).

The README screenshots are a separate job, captured on screen from the built app: `make app`, then `make screenshots` (see [../images/README.md](../images/README.md)).

To change the sample text on the banner, edit `banner.html` and `social.html`; keep the sentence true to the README's opening line and update `BrandPagesTests.swift` with it.
