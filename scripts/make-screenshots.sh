#!/bin/bash
# Renders the README screenshots from the built bundle into docs/images. The app draws them off
# screen from sample data (`--render-review`): it starts no menu-bar app, touches no settings and
# sends nothing to an installed copy. Needs build/Last Track.app (make app) and python3 with
# Pillow, which reduces each image to 256 colours and assembles the animation.
#
#   scripts/make-screenshots.sh
#
# Outputs
#   docs/images/popover-dark.png, popover-light.png        busy popover, English
#   docs/images/popover-dark-fr.png, popover-light-fr.png  the same in French
#   docs/images/countdown.png, countdown-fr.png            the shutdown countdown panel
#   docs/images/popover-motion.gif                         eight frames over two seconds, looping
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

[[ -x "$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE" ]] || { echo "missing $APP_BUNDLE (run make app)" >&2; exit 1; }
python3 -c "import PIL" 2>/dev/null || { echo "python3 cannot import PIL (Pillow)" >&2; exit 1; }

RENDERS="$BUILD_DIR/screenshots"
rm -rf "$RENDERS"
"$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE" --render-review "$RENDERS" >/dev/null

python3 - "$RENDERS" "$ROOT/docs/images" <<'PY'
import sys
from pathlib import Path
from PIL import Image

renders, images = Path(sys.argv[1]), Path(sys.argv[2])

def reduce(image):
    return image.convert("RGB").quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)

copies = {
    "busy-en-dark.png": "popover-dark.png",
    "busy-en-light.png": "popover-light.png",
    "busy-fr-dark.png": "popover-dark-fr.png",
    "busy-fr-light.png": "popover-light-fr.png",
    "countdown-panel-en.png": "countdown.png",
    "countdown-panel-fr.png": "countdown-fr.png",
}
for source, target in copies.items():
    reduce(Image.open(renders / source)).save(images / target, optimize=True)

# The strip is eight popovers 320 pt wide (640 px at 2x), 12 pt apart inside a 12 pt margin, each
# under a time label. The first row that differs from the margin at a frame's left edge is the
# top of the popovers.
strip = Image.open(renders / "busy-strip-en-dark.png").convert("RGB")
margin, width, gap, count = 24, 640, 24, 8
background = strip.getpixel((2, 2))
def differs(pixel):
    return max(abs(a - b) for a, b in zip(pixel, background)) > 6
top = next(y for y in range(strip.height) if differs(strip.getpixel((margin + 4, y))))
frames = [
    strip.crop((margin + i * (width + gap), top, margin + i * (width + gap) + width, strip.height - margin))
    for i in range(count)
]
sheet = Image.new("RGB", (width, frames[0].height * count))
for i, frame in enumerate(frames):
    sheet.paste(frame, (0, i * frame.height))
palette = sheet.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
indexed = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in frames]
indexed[0].save(images / "popover-motion.gif", save_all=True, append_images=indexed[1:],
                duration=250, loop=0, optimize=True)
PY
echo "wrote the screenshots to docs/images"
