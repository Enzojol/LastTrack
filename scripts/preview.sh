#!/bin/bash
# Draws the popover from sample data off screen into build/preview.png and exits. Starts no
# menu-bar app, touches no settings and sends nothing to the installed app.
#
#   scripts/preview.sh [output.png]
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

OUT="${1:-$BUILD_DIR/preview.png}"
mkdir -p "$(dirname "$OUT")"
swift run -c release "$APP_EXECUTABLE" --render-preview "$OUT"
echo "wrote $OUT"
