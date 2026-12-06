# Fonts

The typefaces of the interface. Each one is under the SIL Open Font License 1.1; its licence text sits next to it. They were taken unmodified from the [google/fonts](https://github.com/google/fonts) repository; only the file name of the variable font was shortened.

| File | Family | Upstream path in google/fonts | Used for |
|---|---|---|---|
| `Doto-Variable.ttf` | Doto (axes `wght` 100 to 900, `ROND` 0 to 100) | `ofl/doto/Doto[ROND,wght].ttf` | Dot-matrix text on the display |
| `BarlowSemiCondensed-Regular.ttf`, `-Medium.ttf`, `-SemiBold.ttf` | Barlow Semi Condensed | `ofl/barlowsemicondensed/` | Switch titles, details, legends, footer, the Cancel key |
| `Michroma-Regular.ttf` | Michroma | `ofl/michroma/Michroma-Regular.ttf` | The printed wordmark of the board; bundled with the others, though the popover and the countdown panel, like the board's, do not set any text in it |
| `*-OFL.txt` | | `OFL.txt` of each family | Licence texts |

`scripts/build-app.sh` copies this folder into `Contents/Resources/Fonts` of the app bundle, and `Typeface.registerBundledFonts()` registers the files for the process at launch. When they cannot be found (a test run, `swift run` outside a checkout), the views fall back to system faces. The seven-segment digits, the glyphs and the plate are drawn in code; no font is involved.
