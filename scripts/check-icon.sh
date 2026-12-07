#!/bin/bash
# Checks the icon files of an app bundle. A bundle has one of two shapes:
#
#   layered   Contents/Resources/Assets.car and AppIcon.icns, Info.plist with CFBundleIconFile
#             and CFBundleIconName (what a build with Xcode's actool makes)
#   classic   AppIcon.icns only, Info.plist with CFBundleIconFile and no CFBundleIconName
#             (what a build with the Command Line Tools alone makes)
#
# Either shape passes; a mix of the two fails, because Info.plist would name an icon the bundle
# lacks or leave an Assets.car unused.
#
#   scripts/check-icon.sh <bundle>                    either shape
#   scripts/check-icon.sh --require-layered <bundle>  only the layered shape (a release)
set -euo pipefail

REQUIRE_LAYERED=0
if [[ "${1:-}" == "--require-layered" ]]; then REQUIRE_LAYERED=1; shift; fi
[[ $# -eq 1 ]] || { echo "usage: $0 [--require-layered] <bundle>" >&2; exit 2; }
BUNDLE="$1"
[[ -d "$BUNDLE" ]] || { echo "icon check: no bundle at $BUNDLE" >&2; exit 1; }

plist="$BUNDLE/Contents/Info.plist"
resources="$BUNDLE/Contents/Resources"
plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || echo "<missing>"; }

failures=0
fail() { echo "icon check: $*" >&2; failures=$((failures + 1)); }

[[ -s "$resources/AppIcon.icns" ]] || fail "no AppIcon.icns in $resources"
[[ "$(plist_value CFBundleIconFile)" == "AppIcon" ]] \
    || fail "CFBundleIconFile is $(plist_value CFBundleIconFile), expected AppIcon"

has_car=0
[[ -s "$resources/Assets.car" ]] && has_car=1
icon_name="$(plist_value CFBundleIconName)"

if [[ $has_car -eq 1 ]]; then
    [[ "$icon_name" == "AppIcon" ]] || fail "Assets.car is present but CFBundleIconName is $icon_name, expected AppIcon"
else
    [[ "$icon_name" == "<missing>" ]] || fail "CFBundleIconName is $icon_name but the bundle has no Assets.car"
    if [[ $REQUIRE_LAYERED -eq 1 ]]; then
        fail "the bundle has no layered icon (Assets.car): build the release on a machine with the full Xcode, where actool is installed"
    fi
fi

if [[ $failures -gt 0 ]]; then exit 1; fi
if [[ $has_car -eq 1 ]]; then echo "icon: layered ($BUNDLE)"; else echo "icon: classic ($BUNDLE)"; fi
