#!/bin/bash
# Fails when the places that carry the version disagree. The source of truth is
# LastTrackVersion.current in Sources/LastTrackCore/Basics.swift.
#
#   scripts/check-version.sh                  source, plus build/Last Track.app when it exists
#   scripts/check-version.sh --bundle <path>  check that bundle (it must exist)
#   scripts/check-version.sh --tag v0.1.0     the tag must be v<version>, and CHANGELOG.md must have
#                                             a `## <version>` heading (CHANGELOG_FILE overrides the path)
#
# Also checks the version in .claude-plugin/plugin.json. Checks the bundle's Info.plist (short version, build number, minimum macOS) and the version the
# bundled CLI prints. Runs `lasttrack --version` only, which prints and exits.
set -euo pipefail
source "$(dirname "$0")/common.sh"

BUNDLE=""
TAG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --bundle) BUNDLE="${2:?--bundle needs a path}"; shift 2 ;;
        --tag) TAG="${2:?--tag needs a tag name}"; shift 2 ;;
        *) echo "usage: $0 [--bundle <path>] [--tag vX.Y.Z]" >&2; exit 2 ;;
    esac
done

failures=0
fail() { echo "version check: $*" >&2; failures=$((failures + 1)); }

VERSION="$(app_version)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || fail "'$VERSION' is not a semantic version"

if [[ -n "$TAG" && "$TAG" != "v$VERSION" ]]; then
    fail "tag $TAG does not match the source version v$VERSION"
fi

# A release has notes: the changelog needs a heading for the version, `## 0.1.0` or `## 0.1.0 - date`.
if [[ -n "$TAG" ]]; then
    changelog="${CHANGELOG_FILE:-$ROOT/CHANGELOG.md}"
    if [[ ! -f "$changelog" ]]; then
        fail "no changelog at $changelog"
    elif ! grep -Eq "^## ${VERSION//./\\.}( |\$)" "$changelog"; then
        fail "$(basename "$changelog") has no '## $VERSION' heading"
    fi
fi

# The Claude Code plugin pins its users to the version it declares.
plugin_manifest="$(dirname "$0")/../.claude-plugin/plugin.json"
if [[ -f "$plugin_manifest" ]]; then
    plugin_version="$(plutil -extract version raw -o - "$plugin_manifest" 2>/dev/null || echo "<missing>")"
    [[ "$plugin_version" == "$VERSION" ]] || fail ".claude-plugin/plugin.json says $plugin_version, source is $VERSION"
fi

if [[ -z "$BUNDLE" && -d "$APP_BUNDLE" ]]; then BUNDLE="$APP_BUNDLE"; fi
if [[ -n "$BUNDLE" ]]; then
    [[ -d "$BUNDLE" ]] || { echo "version check: no bundle at $BUNDLE" >&2; exit 1; }
    plist="$BUNDLE/Contents/Info.plist"
    plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || echo "<missing>"; }

    [[ "$(plist_value CFBundleShortVersionString)" == "$VERSION" ]] \
        || fail "CFBundleShortVersionString is $(plist_value CFBundleShortVersionString), source is $VERSION"
    [[ "$(plist_value CFBundleVersion)" == "$VERSION" ]] \
        || fail "CFBundleVersion is $(plist_value CFBundleVersion), source is $VERSION"
    [[ "$(plist_value CFBundleIdentifier)" == "$(bundle_identifier)" ]] \
        || fail "CFBundleIdentifier is $(plist_value CFBundleIdentifier), source is $(bundle_identifier)"
    [[ "$(plist_value LSMinimumSystemVersion)" == "$(min_system_version)" ]] \
        || fail "LSMinimumSystemVersion is $(plist_value LSMinimumSystemVersion), Package.swift says $(min_system_version)"

    cli="$BUNDLE/Contents/MacOS/$CLI_NAME"
    if [[ -x "$cli" ]]; then
        printed="$("$cli" --version)"
        [[ "$printed" == "$CLI_NAME $VERSION" ]] || fail "bundled CLI prints '$printed', source is $VERSION"
    else
        fail "no CLI at $cli"
    fi
fi

if [[ $failures -gt 0 ]]; then exit 1; fi
echo "version $VERSION is consistent${BUNDLE:+ ($BUNDLE)}${TAG:+ ($TAG)}"
