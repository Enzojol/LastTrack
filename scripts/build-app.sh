#!/bin/bash
# Builds build/Last Track.app from a release build: the menu-bar app plus the lasttrack CLI.
# Does not launch anything.
#
#   scripts/build-app.sh                              ad hoc signed (default, no Apple account)
#   CODESIGN_IDENTITY="Developer ID Application: ..." scripts/build-app.sh
#                                                     signed with that identity, hardened runtime,
#                                                     secure timestamp, scripts/app.entitlements
#   NOTARIZE=1 NOTARY_PROFILE=<profile> CODESIGN_IDENTITY=... scripts/build-app.sh
#                                                     also notarizes and staples (see below)
#
# Environment:
#   CODESIGN_IDENTITY  name or SHA-1 of a signing identity in a keychain; unset or "-" means ad hoc
#   NOTARIZE           1 to notarize and staple after signing (needs a Developer ID identity)
#   NOTARY_PROFILE     keychain profile name created once with
#                      `xcrun notarytool store-credentials <profile>`
#   COPYRIGHT_HOLDER   text after the year in NSHumanReadableCopyright (default: the Last Track authors)
#   COPYRIGHT_YEAR     year in NSHumanReadableCopyright (default 2026, fixed for repeatable builds)
#   DEVELOPMENT_REGION CFBundleDevelopmentRegion (default en, the base language of the interface)
#
# The app icon comes in two forms, both committed and both redrawn by scripts/make-brand.sh:
#   Assets/AppIcon.icon  the layered Liquid Glass document. actool (Xcode) compiles it, for the
#                        package's minimum macOS, into Contents/Resources/Assets.car, which
#                        Info.plist names with CFBundleIconName. macOS 26 draws the glass from it;
#                        the car also carries flat renders of it for earlier systems.
#   Assets/AppIcon.icns  the classic icon on Apple's grid, copied to Contents/Resources/AppIcon.icns
#                        and named with CFBundleIconFile, for any system that does not read the car.
# Assets.car is compiled at each build and never committed: actool names its renditions
# differently every run, so its bytes are not repeatable even though its pictures are.
# Both are copied before signing, so the signature seals them.
# actool ships only with the full Xcode. Without it (the Command Line Tools alone) the build still
# completes: the bundle gets AppIcon.icns only, no Assets.car and no CFBundleIconName, and the
# script says so on stderr. scripts/release.sh refuses such a bundle.
#
# CFBundleLocalizations lists the languages of `Language` in Sources/LastTrackCore/Localization, so
# that System Settings offers a per-app language. The strings themselves are Swift code, not
# .lproj resources.
#
# The notarization path was written from Apple's documentation and has never been run: it needs a
# paid Apple Developer account, a Developer ID Application certificate and stored credentials, none
# of which exist where this was written.
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$ROOT"

ICON_SOURCE="$ROOT/Assets/AppIcon.icns"
ICON_DOCUMENT="$ROOT/Assets/AppIcon.icon"
ICON_BUILD="$BUILD_DIR/app-icon"
[[ -f "$ICON_SOURCE" ]] || { echo "missing $ICON_SOURCE (scripts/make-brand.sh draws it)" >&2; exit 1; }
[[ -f "$ICON_DOCUMENT/icon.json" ]] || { echo "missing $ICON_DOCUMENT (scripts/make-brand.sh writes it)" >&2; exit 1; }
# The sources call macOS 26 APIs behind #available checks, so the compiler needs the macOS 26 SDK,
# which the Command Line Tools for Xcode 26 carry as well as Xcode 26.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
[[ -n "$SDK_VERSION" ]] \
    || { echo "no macOS SDK found: install the Command Line Tools for Xcode 26 (xcode-select --install) or Xcode 26" >&2; exit 1; }
[[ "${SDK_VERSION%%.*}" -ge 26 ]] \
    || { echo "the macOS $SDK_VERSION SDK is too old: building needs the macOS 26 SDK, from the Command Line Tools for Xcode 26 or Xcode 26" >&2; exit 1; }
LAYERED_ICON=1
if ! xcrun --find actool >/dev/null 2>&1; then
    LAYERED_ICON=0
    echo "layered icon skipped: actool needs the full Xcode and was not found; the app is otherwise complete and uses the classic icon" >&2
fi

VERSION="$(app_version)"
BUNDLE_ID="$(bundle_identifier)"
MIN_OS="$(min_system_version)"
COPYRIGHT_YEAR="${COPYRIGHT_YEAR:-2026}"
COPYRIGHT_HOLDER="${COPYRIGHT_HOLDER:-$COPYRIGHT_HOLDER_DEFAULT}"
DEVELOPMENT_REGION="${DEVELOPMENT_REGION:-en}"
LOCALIZATIONS=""
while IFS= read -r code; do
    LOCALIZATIONS="$LOCALIZATIONS        <string>$code</string>
"
done < <(app_languages)
SIGN_ID="${CODESIGN_IDENTITY:-}"
[[ "$SIGN_ID" == "-" ]] && SIGN_ID=""
NOTARIZE="${NOTARIZE:-0}"
ICON_NAME_ENTRY=""
if [[ $LAYERED_ICON -eq 1 ]]; then
    ICON_NAME_ENTRY="    <key>CFBundleIconName</key>
    <string>AppIcon</string>
"
fi

if [[ "$NOTARIZE" == "1" ]]; then
    [[ -n "$SIGN_ID" ]] || { echo "NOTARIZE=1 needs CODESIGN_IDENTITY (a Developer ID Application identity)" >&2; exit 1; }
    [[ -n "${NOTARY_PROFILE:-}" ]] || { echo "NOTARIZE=1 needs NOTARY_PROFILE (a notarytool keychain profile name)" >&2; exit 1; }
fi

swift build -c release --product "$APP_EXECUTABLE"
swift build -c release --product "$CLI_NAME"
BIN="$(swift build -c release --show-bin-path)"

# actool also writes its own AppIcon.icns; the committed one, drawn on the grid at every size up
# to 1024, takes its place. Paths are absolute: actool resolves relative ones elsewhere.
if [[ $LAYERED_ICON -eq 1 ]]; then
    rm -rf "$ICON_BUILD"
    mkdir -p "$ICON_BUILD"
    xcrun actool "$ICON_DOCUMENT" --compile "$ICON_BUILD" --platform macosx --target-device mac \
        --minimum-deployment-target "$MIN_OS" --app-icon AppIcon \
        --output-partial-info-plist "$ICON_BUILD/partial.plist" \
        --errors --warnings --output-format human-readable-text >"$ICON_BUILD/actool.log" 2>&1 \
        || { cat "$ICON_BUILD/actool.log" >&2; echo "actool could not compile $ICON_DOCUMENT" >&2; exit 1; }
    [[ -s "$ICON_BUILD/Assets.car" ]] || { cat "$ICON_BUILD/actool.log" >&2; echo "actool wrote no Assets.car" >&2; exit 1; }
    [[ "$(plutil -extract CFBundleIconName raw -o - "$ICON_BUILD/partial.plist")" == "AppIcon" ]] \
        || { echo "actool did not name the icon AppIcon" >&2; exit 1; }
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
if [[ $LAYERED_ICON -eq 1 ]]; then
    cp "$ICON_BUILD/Assets.car" "$APP_BUNDLE/Contents/Resources/Assets.car"
fi
cp "$ICON_SOURCE" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$BIN/$APP_EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE"
cp "$BIN/$CLI_NAME" "$APP_BUNDLE/Contents/MacOS/$CLI_NAME"

# NSAppleEventsUsageDescription: the app asks loginwindow to shut the Mac down (an Apple event),
# and macOS shows this text in the permission prompt.
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${PRODUCT_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${PRODUCT_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_EXECUTABLE}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
${ICON_NAME_ENTRY}    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>${DEVELOPMENT_REGION}</string>
    <key>CFBundleLocalizations</key>
    <array>
${LOCALIZATIONS}    </array>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_OS}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © ${COPYRIGHT_YEAR} ${COPYRIGHT_HOLDER}</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>${PRODUCT_NAME} asks macOS to shut this Mac down once every agent is done. It only does so when you have turned that switch on.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

# Inner executable first, then the bundle. The CLI sends no Apple event, so it gets no entitlement.
if [[ -z "$SIGN_ID" ]]; then
    codesign --force --sign - "$APP_BUNDLE/Contents/MacOS/$CLI_NAME"
    codesign --force --sign - "$APP_BUNDLE"
else
    codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$APP_BUNDLE/Contents/MacOS/$CLI_NAME"
    codesign --force --sign "$SIGN_ID" --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
fi
codesign --verify --strict "$APP_BUNDLE"

if [[ -n "$SIGN_ID" ]]; then
    # Notarization refuses a bundle without the hardened runtime or the secure timestamp.
    details="$(codesign -dvv "$APP_BUNDLE" 2>&1)"
    grep -q "flags=.*runtime" <<<"$details" || { echo "signed bundle lacks the hardened runtime" >&2; exit 1; }
    grep -q "^Timestamp=" <<<"$details" || { echo "signed bundle has no secure timestamp" >&2; exit 1; }
fi

if [[ "$NOTARIZE" == "1" ]]; then
    SUBMIT_ZIP="$BUILD_DIR/notarize-submit.zip"
    rm -f "$SUBMIT_ZIP"
    ditto -c -k --keepParent "$APP_BUNDLE" "$SUBMIT_ZIP"
    result="$(xcrun notarytool submit "$SUBMIT_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist)"
    rm -f "$SUBMIT_ZIP"
    status="$(plutil -extract status raw -o - - <<<"$result")"
    if [[ "$status" != "Accepted" ]]; then
        id="$(plutil -extract id raw -o - - <<<"$result" 2>/dev/null || true)"
        echo "notarization ended with status: $status" >&2
        [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        exit 1
    fi
    xcrun stapler staple "$APP_BUNDLE"
    xcrun stapler validate "$APP_BUNDLE"
    spctl --assess --type execute --verbose=2 "$APP_BUNDLE"
fi

"$ROOT/scripts/check-version.sh" --bundle "$APP_BUNDLE"
"$ROOT/scripts/check-icon.sh" "$APP_BUNDLE"

mode="ad hoc signed"
[[ -n "$SIGN_ID" ]] && mode="signed with $SIGN_ID (hardened runtime)"
[[ "$NOTARIZE" == "1" ]] && mode="$mode, notarized and stapled"
echo "built $APP_BUNDLE ($mode)"
