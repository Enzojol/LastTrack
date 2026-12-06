#!/bin/bash
# Draws the menu-bar panel from sample data off screen into build/preview.png and exits: real
# system controls, on a stand-in for the desktop and the system's glass (see Stage.swift). Needs
# no screen and no permission. Starts no menu-bar app, touches no settings and sends nothing to
# the installed app. Every state, both languages and both appearances:
# `swift run LastTrackApp --render-review <folder>`.
#
#   scripts/preview.sh [output.png]
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

OUT="${1:-$BUILD_DIR/preview.png}"
mkdir -p "$(dirname "$OUT")"
swift run -c release "$APP_EXECUTABLE" --render-preview "$OUT"
echo "wrote $OUT"
