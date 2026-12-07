#!/bin/bash
# Captures the README screenshots from the built bundle into docs/images, real glass included.
#
# NEEDS A SCREEN AND SCREEN RECORDING PERMISSION for the terminal that runs it (System Settings >
# Privacy & Security > Screen Recording); without it the pictures show the desktop only. The app
# shows each state for about a second in windows of its own in the middle of the screen, over a
# backdrop it draws, and captures only that rectangle (`--capture-review`): it starts no menu-bar
# app, touches no settings, sends nothing to an installed copy and never takes the keyboard. Leave
# the screen alone for the minute and a half it takes. Needs build/Last Track.app (make app) and
# python3 with Pillow, which reduces each image to 256 colours and assembles the animation.
#
#   scripts/make-screenshots.sh
#
# For a quick look without a screen, the off-screen renders (`--render-review`) draw every state
# with an opaque stand-in where the glass would be; they are review material, not documentation.
#
# Outputs
#   docs/images/popover-dark.png, popover-light.png        busy panel, English
#   docs/images/popover-dark-fr.png, popover-light-fr.png  the same in French
#   docs/images/manual-hold.png, manual-hold-fr.png        nobody at work, kept awake by hand
#   docs/images/countdown.png, countdown-fr.png            the shutdown countdown alert
#   docs/images/countdown-sleep.png, countdown-sleep-fr.png  the same alert for sleep
#   docs/images/settings.png, settings-fr.png              the Settings window, Dark mode: end action, sleep and power
#   docs/images/settings-notifications.png, ...-fr.png     the notifications section
#   docs/images/settings-more.png, settings-more-fr.png    agents, then countdown sound and language
#                                                          (the form is taller than a screen: the real window scrolls, the captures show it in three parts)
#   docs/images/popover-motion.gif                         eight frames over two seconds, looping
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

[[ -x "$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE" ]] || { echo "missing $APP_BUNDLE (run make app)" >&2; exit 1; }
python3 -c "import PIL" 2>/dev/null || { echo "python3 cannot import PIL: install Pillow (python3 -m pip install --user Pillow)" >&2; exit 1; }

CAPTURES="$BUILD_DIR/screenshots"
rm -rf "$CAPTURES"
"$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE" --capture-review "$CAPTURES" >/dev/null

python3 - "$CAPTURES" "$ROOT/docs/images" <<'PY'
import sys
from pathlib import Path
from PIL import Image

captures, images = Path(sys.argv[1]), Path(sys.argv[2])

def reduce(image):
    return image.convert("RGB").quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)

copies = {
    "busy-en-dark.png": "popover-dark.png",
    "busy-en-light.png": "popover-light.png",
    "busy-fr-dark.png": "popover-dark-fr.png",
    "busy-fr-light.png": "popover-light-fr.png",
    "manual-hold-en-dark.png": "manual-hold.png",
    "manual-hold-fr-dark.png": "manual-hold-fr.png",
    "countdown-panel-en-dark.png": "countdown.png",
    "countdown-panel-fr-dark.png": "countdown-fr.png",
    "sleep-countdown-panel-en-dark.png": "countdown-sleep.png",
    "sleep-countdown-panel-fr-dark.png": "countdown-sleep-fr.png",
    "settings-en-dark.png": "settings.png",
    "settings-fr-dark.png": "settings-fr.png",
    "settings-notifications-en-dark.png": "settings-notifications.png",
    "settings-notifications-fr-dark.png": "settings-notifications-fr.png",
    "settings-more-en-dark.png": "settings-more.png",
    "settings-more-fr-dark.png": "settings-more-fr.png",
}
for source, target in copies.items():
    reduce(Image.open(captures / source)).save(images / target, optimize=True)

# Eight captures of the busy panel a quarter of a second apart, English and Dark, all the same size.
frames = [Image.open(captures / f"busy-motion-{i}.png").convert("RGB") for i in range(8)]
sheet = Image.new("RGB", (frames[0].width, frames[0].height * len(frames)))
for i, frame in enumerate(frames):
    sheet.paste(frame, (0, i * frame.height))
palette = sheet.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
indexed = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in frames]
indexed[0].save(images / "popover-motion.gif", save_all=True, append_images=indexed[1:],
                duration=250, loop=0, optimize=True)
PY
echo "wrote the screenshots to docs/images"
