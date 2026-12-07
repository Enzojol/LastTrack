#!/bin/bash
# Regenerates every brand asset from the committed sources in Assets/src. Needs macOS, Google
# Chrome, python3 and network access the first time (to install two pinned Python packages into
# build/brand-venv for the wordmark outlines). Never touches the app, the system or git.
#
#   scripts/make-brand.sh            redraw everything
#   scripts/make-brand.sh --check    redraw, then fail if a tracked output changed (for CI)
#
# Environment:
#   CHROME   path of the Chrome binary (default: the one in /Applications)
#
# Outputs
#   Assets/AppIcon.icon                    the layered Liquid Glass icon; build-app.sh compiles it
#   Assets/AppIcon.icns                    the classic icon for macOS 14 and 15, wired in by build-app.sh
#   docs/brand/app-icon-1024.png           the 1024 px classic icon
#   docs/brand/icon-sizes.png              check sheet: 16 to 512 px on light and dark
#   docs/brand/wordmark-ink.svg            wordmark in Inter semibold, ink for light backgrounds, outlined
#   docs/brand/wordmark-light.svg          wordmark in Inter semibold, paper for dark backgrounds, outlined
#   docs/images/banner.png                 README banner, 1200 x 400 drawn at 2x (2400 x 800): the icon,
#                                          the wordmark, the tagline and a frosted-glass card, on a soft
#                                          indigo field
#   docs/images/social-preview.png         GitHub social preview, 1280 x 640, the same composition
#
# The text face is Inter (SIL Open Font License 1.1) in Assets/fonts/Inter; nothing there ships in
# the app.
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$CHROME" ]] || { echo "Chrome not found at $CHROME (set CHROME)" >&2; exit 1; }
command -v iconutil >/dev/null || { echo "iconutil not found (this script needs macOS)" >&2; exit 1; }

SRC="$ROOT/Assets/src"
OUT="$BUILD_DIR/brand"
PNG="$OUT/png"
VENV="$BUILD_DIR/brand-venv"
FONTTOOLS_VERSION="4.60.2"
UHARFBUZZ_VERSION="0.51.7"
rm -rf "$OUT"
mkdir -p "$PNG" "$ROOT/docs/brand" "$ROOT/docs/images"

# Renders a page or an SVG to a PNG of exactly WxH CSS pixels, transparent where the page is.
# Usage: shoot <url> <png> <width> <height> [scale]
shoot() {
    "$CHROME" --headless=new --disable-gpu --hide-scrollbars --no-first-run \
        --default-background-color=00000000 --virtual-time-budget=5000 \
        --window-size="$3,$4" --force-device-scale-factor="${5:-1}" \
        --screenshot="$2" "$1" >/dev/null 2>&1 || true
    [[ -s "$2" ]] || { echo "Chrome produced no image for $1" >&2; exit 1; }
}

# 1. Wordmark outlines in Inter (the icon and the pages come after: the pages show the wordmark).
if [[ ! -x "$VENV/bin/python" ]] || ! "$VENV/bin/python" -c "import fontTools, uharfbuzz" 2>/dev/null; then
    echo "installing fonttools and uharfbuzz into $VENV"
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install --quiet --disable-pip-version-check \
        "fonttools==$FONTTOOLS_VERSION" "uharfbuzz==$UHARFBUZZ_VERSION"
fi
"$VENV/bin/python" "$SRC/wordmark.py" "$ROOT/docs/brand"

# 2. App icon: the Liquid Glass document (compiled by build-app.sh), then one classic drawing per
#    size, an iconset and the .icns for macOS 14 and 15. build/brand/icon-master.svg is the
#    full-bleed 1024 master and build/brand/icon-1024.svg the 1024 icon on the grid, for pages.
SIZES="16 32 64 128 256 512 1024"
rm -rf "$ROOT/Assets/AppIcon.icon"
python3 "$SRC/icon.py" "$OUT" --document "$ROOT/Assets/AppIcon.icon" $SIZES
for s in $SIZES; do
    shoot "file://$OUT/icon-$s.svg" "$PNG/icon-$s.png" "$s" "$s"
done
SET="$OUT/AppIcon.iconset"
mkdir -p "$SET"
cp "$PNG/icon-16.png"   "$SET/icon_16x16.png"
cp "$PNG/icon-32.png"   "$SET/icon_16x16@2x.png"
cp "$PNG/icon-32.png"   "$SET/icon_32x32.png"
cp "$PNG/icon-64.png"   "$SET/icon_32x32@2x.png"
cp "$PNG/icon-128.png"  "$SET/icon_128x128.png"
cp "$PNG/icon-256.png"  "$SET/icon_128x128@2x.png"
cp "$PNG/icon-256.png"  "$SET/icon_256x256.png"
cp "$PNG/icon-512.png"  "$SET/icon_256x256@2x.png"
cp "$PNG/icon-512.png"  "$SET/icon_512x512.png"
cp "$PNG/icon-1024.png" "$SET/icon_512x512@2x.png"
mkdir -p "$ROOT/Assets"
iconutil --convert icns "$SET" --output "$ROOT/Assets/AppIcon.icns"
cp "$PNG/icon-1024.png" "$ROOT/docs/brand/app-icon-1024.png"
shoot "file://$SRC/icon-sheet.html" "$ROOT/docs/brand/icon-sizes.png" 1240 1160

# 3. Banner (drawn at 2x) and social preview: they show the icon from step 2 and the wordmark from step 1.
shoot "file://$SRC/banner.html" "$ROOT/docs/images/banner.png" 1200 400 2
shoot "file://$SRC/social.html" "$ROOT/docs/images/social-preview.png" 1280 640

# 4. Nothing personal in what was written: no home folder, no user name, no account.
outputs=("$ROOT/Assets/AppIcon.icns" "$ROOT/Assets/AppIcon.icon/icon.json" "$ROOT"/Assets/AppIcon.icon/Assets/* "$ROOT"/docs/brand/* "$ROOT/docs/images/banner.png" "$ROOT/docs/images/social-preview.png")
for needle in "$HOME" "$(id -un)"; do
    [[ -n "$needle" && ${#needle} -ge 3 ]] || continue
    if LC_ALL=C grep -a -l -F -- "$needle" "${outputs[@]}" >/dev/null 2>&1; then
        echo "an output contains '$needle'; refusing to leave it in place" >&2
        LC_ALL=C grep -a -l -F -- "$needle" "${outputs[@]}" >&2
        exit 1
    fi
done

echo "brand assets written"
if [[ "$CHECK" == "1" ]]; then
    # Untracked files count too: the icon document is a folder that could gain a layer.
    if ! git -C "$ROOT" diff --quiet -- Assets docs \
        || [[ -n "$(git -C "$ROOT" ls-files --others --exclude-standard -- Assets docs)" ]]; then
        echo "tracked brand outputs differ from a fresh render:" >&2
        git -C "$ROOT" diff --stat -- Assets docs >&2
        exit 1
    fi
fi
