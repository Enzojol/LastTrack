# Images

Nothing here is drawn by hand. `banner.png` and `social-preview.png` come from the sources in `Assets/src` through `scripts/make-brand.sh` (see `docs/brand/README.md`). The screenshots are rendered off screen by the built app from sample data, through `scripts/make-screenshots.sh` (`make screenshots`, after `make app`), which also reduces them to 256 colours and assembles the animation. Run it again after a change to the interface, and commit the result with that change.

When an image is added, link it from both READMEs (`README.md` and `README.fr.md`) in the same commit, never before, so the READMEs never point to a missing file.

| File | What it shows |
|---|---|
| `banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800): wordmark, one sentence, a small display of three agents with their times. In both READMEs |
| `social-preview.png` | GitHub social preview, 1280 x 640, to upload in the repository settings (never uploaded from here) |
| `popover-dark.png`, `popover-light.png` | The busy popover in Dark and Light mode, English: two working sessions with subagents, a waiting session, both switches on |
| `popover-dark-fr.png`, `popover-light-fr.png` | The same in French, for `README.fr.md` |
| `popover-motion.gif` | Eight frames of the dark popover a quarter of a second apart, looping: level bars, the breathing pause mark, a time ticking over |
| `countdown.png`, `countdown-fr.png` | The shutdown countdown panel, English and French |

Planned: `cli.png`, `lasttrack status` in a terminal.
