#!/bin/bash
# Tests scripts/check-icon.sh against bundles made in a temporary folder: no build, no Xcode.
set -euo pipefail
source "$(dirname "$0")/common.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
CHECK="$ROOT/scripts/check-icon.sh"

# make_bundle <name> <car 0|1> <icon name or empty>: prints the bundle path.
make_bundle() {
    local dir="$WORK/$1.app"
    mkdir -p "$dir/Contents/Resources"
    printf 'icns' > "$dir/Contents/Resources/AppIcon.icns"
    if [[ "$2" == "1" ]]; then printf 'car' > "$dir/Contents/Resources/Assets.car"; fi
    {
        echo '<?xml version="1.0" encoding="UTF-8"?>'
        echo '<plist version="1.0"><dict><key>CFBundleIconFile</key><string>AppIcon</string>'
        if [[ -n "$3" ]]; then echo "<key>CFBundleIconName</key><string>$3</string>"; fi
        echo '</dict></plist>'
    } > "$dir/Contents/Info.plist"
    printf '%s\n' "$dir"
}

failures=0
# expect <pass|fail> <label> <command...>
expect() {
    local want="$1" label="$2"
    shift 2
    local got=pass
    "$@" >/dev/null 2>&1 || got=fail
    if [[ "$got" == "$want" ]]; then
        echo "ok   $label"
    else
        echo "FAIL $label (wanted $want)"
        failures=$((failures + 1))
    fi
}

layered="$(make_bundle layered 1 AppIcon)"
classic="$(make_bundle classic 0 "")"
named_without_car="$(make_bundle named-without-car 0 AppIcon)"
car_without_name="$(make_bundle car-without-name 1 "")"
no_icns="$(make_bundle no-icns 0 "")"
rm "$no_icns/Contents/Resources/AppIcon.icns"

expect pass "layered bundle passes"                    "$CHECK" "$layered"
expect pass "classic bundle passes"                    "$CHECK" "$classic"
expect fail "icon name without a car fails"            "$CHECK" "$named_without_car"
expect fail "car without an icon name fails"           "$CHECK" "$car_without_name"
expect fail "missing icns fails"                       "$CHECK" "$no_icns"
expect pass "layered passes when layered is required"  "$CHECK" --require-layered "$layered"
expect fail "classic fails when layered is required"   "$CHECK" --require-layered "$classic"
expect fail "missing bundle fails"                     "$CHECK" "$WORK/none.app"

if [[ $failures -ne 0 ]]; then
    echo "$failures failed" >&2
    exit 1
fi
echo "all passed"
