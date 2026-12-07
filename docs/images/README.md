# Images

Nothing here is drawn by hand. `banner.png` and `social-preview.png` come from the sources in `Assets/src` through `scripts/make-brand.sh` (see `docs/brand/README.md`). The screenshots are captured on screen by the built app from sample data, through `scripts/make-screenshots.sh` (`make screenshots`, after `make app`), which also reduces them to 256 colours and assembles the animation. It needs a Mac with a screen and Screen Recording permission for the terminal: the app shows each state in its own windows over a backdrop it draws and captures only that rectangle, so the pictures show the real Liquid Glass. Run it again after a change to the interface, and commit the result with that change.

The off-screen renders (`LastTrackApp --render-review <folder>`, `scripts/preview.sh`) need neither, and draw the real system controls, but put an opaque stand-in where the glass would be: they are for review and tests, never for this folder.

When an image is added, link it from both READMEs (`README.md` and `README.fr.md`) in the same commit, never before, so the READMEs never point to a missing file.

| File | What it shows |
|---|---|
| `banner.png` | README banner, 1200 x 400 drawn at 2x (2400 x 800): the icon, the light wordmark, one sentence and one frosted-glass card with sample sessions, on an indigo field. In both READMEs |
| `social-preview.png` | GitHub social preview, 1280 x 640, the same drawing as the banner, to upload in the repository settings (never uploaded from here) |
| `popover-dark.png`, `popover-light.png` | The busy panel in Dark and Light mode, English: sessions with their subagents and times, a waiting session, both switches on, the end action armed |
| `popover-dark-fr.png`, `popover-light-fr.png` | The same in French, for `README.fr.md` |
| `popover-motion.gif` | Eight frames of the dark panel a quarter of a second apart, looping: the activity bars, a time ticking over |
| `countdown.png`, `countdown-fr.png` | The shutdown countdown alert, English and French |
| `countdown-sleep.png`, `countdown-sleep-fr.png` | The same alert worded for the sleep end action |
| `manual-hold.png`, `manual-hold-fr.png` | The panel with nobody at work and the manual hold on, with its time left |
| `settings.png`, `settings-fr.png` | The Settings window, Dark mode, default values, first part: end action, sleep and power. The whole form is taller than a screen, where the real window scrolls, so it is captured in three parts |
| `settings-notifications.png`, `settings-notifications-fr.png` | The second part: notifications and their switches |
| `settings-more.png`, `settings-more-fr.png` | The last part: agents, then countdown sound and language |

Planned: `cli.png`, `lasttrack status` in a terminal.
