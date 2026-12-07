#!/bin/bash
# Builds the app and packs the release artifacts into dist/:
#
#   dist/LastTrack-<version>.zip   the app bundle, made with ditto (keeps signatures and attributes)
#   dist/SHA256SUMS                checksum of the zip, in `shasum -c` format
#
# It builds with scripts/build-app.sh, so CODESIGN_IDENTITY, NOTARIZE and NOTARY_PROFILE apply
# the same way. It fails when the bundle has no layered icon, which needs actool from the full
# Xcode. It never creates a git tag and never creates or uploads a GitHub release: it ends
# by printing what to upload.
#
#   scripts/release.sh                  build and pack
#   scripts/release.sh --no-build       pack the existing build/Last Track.app
#   RELEASE_TAG=v0.1.0 scripts/release.sh   also fail if the tag differs from the source version
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

BUILD=1
[[ "${1:-}" == "--no-build" ]] && { BUILD=0; shift; }
[[ $# -eq 0 ]] || { echo "usage: $0 [--no-build]" >&2; exit 2; }

VERSION="$(app_version)"
if [[ -n "${RELEASE_TAG:-}" ]]; then
    "$ROOT/scripts/check-version.sh" --tag "$RELEASE_TAG"
fi

if [[ $BUILD -eq 1 ]]; then
    # Said before the build rather than after it: without actool the bundle would be refused below.
    xcrun --find actool >/dev/null 2>&1 \
        || { echo "a release needs the layered icon, which only actool from the full Xcode compiles: install Xcode 26 and select it with xcode-select -s" >&2; exit 1; }
    "$ROOT/scripts/build-app.sh"
fi
[[ -d "$APP_BUNDLE" ]] || { echo "no bundle at $APP_BUNDLE: run without --no-build" >&2; exit 1; }
"$ROOT/scripts/check-version.sh" --bundle "$APP_BUNDLE"
# A release carries the layered icon. A build without actool makes a working app with the classic
# icon only, which is fine to try locally but not to ship.
"$ROOT/scripts/check-icon.sh" --require-layered "$APP_BUNDLE"

ZIP_NAME="$PRODUCT_SLUG-$VERSION.zip"
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"
ditto -c -k --keepParent "$APP_BUNDLE" "$DIST_DIR/$ZIP_NAME"

# Relative name inside the file, so `shasum -c SHA256SUMS` works from the download folder.
(cd "$DIST_DIR" && shasum -a 256 "$ZIP_NAME" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)

# The zip must unpack into a bundle that still verifies.
CHECK="$(mktemp -d)"
trap 'rm -rf "$CHECK"' EXIT
ditto -x -k "$DIST_DIR/$ZIP_NAME" "$CHECK"
codesign --verify --strict "$CHECK/$PRODUCT_NAME.app"

echo
echo "packed:"
ls -l "$DIST_DIR"
echo
echo "To publish: create the tag v$VERSION yourself, then upload $DIST_DIR/$ZIP_NAME and $DIST_DIR/SHA256SUMS to the release for that tag."
if [[ -z "${CODESIGN_IDENTITY:-}" || "${CODESIGN_IDENTITY:-}" == "-" ]]; then
    echo "This build is ad hoc signed, not notarized: downloaders must use System Settings > Privacy & Security > Open Anyway."
fi
