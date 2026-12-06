# Images

Nothing here is drawn by hand. `banner.png` and `social-preview.png` come from the sources in `Assets/src` through `scripts/make-brand.sh` (see `docs/brand/README.md`). The screenshots are rendered off screen by the built app from sample data, through `scripts/make-screenshots.sh` (`make screenshots`, after `make app`), which also reduces them to 256 colours and assembles the animation. Run it again after a change to the interface, and commit the result with that change.

When an image is added, link it from both READMEs (`README.md` and `README.fr.md`) in the same commit, never before, so the READMEs never point to a missing file.

| File | What it shows |
|---|---|
| `banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800): wordmark, one sentence, a small display of three agents with their times. In both READMEs |
| `social-preview.png` | GitHub social preview, 1280 x 640, to upload in the repository settings (never uploaded from here) |
| `popover-dark.png`, `popover-light.png` | The busy popover in Dark and Light mode, English: Claude, Codex and other-tool rows with their tags, a waiting session, the end-action selector, both switches on |
| `popover-dark-fr.png`, `popover-light-fr.png` | The same in French, for `README.fr.md` |
| `popover-motion.gif` | Eight frames of the dark popover a quarter of a second apart, looping: level bars, the breathing pause mark, a time ticking over |
| `countdown.png`, `countdown-fr.png` | The shutdown countdown panel, English and French |
| `countdown-sleep.png`, `countdown-sleep-fr.png` | The same panel worded for the sleep end action |
| `manual-hold.png`, `manual-hold-fr.png` | The popover with nobody at work and the manual hold lit, with its time left |
| `settings.png`, `settings-fr.png` | The Settings window, Dark mode, default values |

The screenshots added for the end action, the manual hold and the Settings window were rendered by the same app and reduced to 256 colours the same way, but come from the review renders of that work rather than from `scripts/make-screenshots.sh`; `popover-motion.gif` still shows the earlier layout of the popover and will be redrawn with the next run of the script.

Planned: `cli.png`, `lasttrack status` in a terminal.
