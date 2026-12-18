#!/bin/bash
# Checks the Claude skill against the code it describes. No build, no app.
#
#   scripts/check-skill.sh [--root <dir>]   (--root: check another tree, used by the tests)
#
# - the settings keys, ranges, defaults and list limits in the fenced block of
#   skill/lasttrack/references/settings.md match the Swift sources
#   (Sources/LastTrackCore/Settings.swift and Config.swift);
# - the skill's frontmatter: `name` equals its folder, `description` is at most 1024 characters.
set -euo pipefail
source "$(dirname "$0")/common.sh"

TREE="$ROOT"
if [[ "${1:-}" == "--root" ]]; then TREE="${2:?--root needs a folder}"; shift 2; fi
[[ $# -eq 0 ]] || { echo "usage: $0 [--root <dir>]" >&2; exit 2; }

SETTINGS_SWIFT="$TREE/Sources/LastTrackCore/Settings.swift"
CONFIG_SWIFT="$TREE/Sources/LastTrackCore/Config.swift"
BASICS="$TREE/Sources/LastTrackCore/Basics.swift"
SKILL_DIR="$TREE/skill/lasttrack"
REFERENCE="$SKILL_DIR/references/settings.md"

failures=0
fail() { echo "skill check: $*" >&2; failures=$((failures + 1)); }

for f in "$SETTINGS_SWIFT" "$CONFIG_SWIFT" "$BASICS" "$SKILL_DIR/SKILL.md" "$REFERENCE"; do
    [[ -f "$f" ]] || { echo "skill check: missing $f" >&2; exit 1; }
done

# swift_range <name>: "lo hi" from `static let <name>[: type] = lo...hi` or `lo...(a * b)`.
swift_range() {
    local line lo hi
    line="$(grep -E "static let $1\b" "$SETTINGS_SWIFT" | head -n 1)"
    [[ -n "$line" ]] || { echo "?"; return; }
    line="${line#*= }"
    lo="${line%%...*}"
    hi="${line#*...}"
    echo "$((lo)) $((hi))"
}

# swift_default <parameter>: the default of that parameter in Settings.init.
swift_default() {
    sed -n "s/.*[ (]$1: [A-Za-z]* = \\([0-9][0-9]*\\).*/\\1/p" "$SETTINGS_SWIFT" | head -n 1
}

# The fenced block under "Machine-readable ranges".
block="$(awk '/^## Machine-readable ranges/{on=1} on && /^```text/{f=1; next} f && /^```/{exit} f' "$REFERENCE")"
[[ -n "$block" ]] || { echo "skill check: no machine-readable block in $REFERENCE" >&2; exit 1; }

# Keys: the ConfigKey cases, in order.
expected_keys="$(awk '/^public enum ConfigKey/{on=1; next} on && /^    case /{sub(/^    case /, ""); print; next} on && /^$/{exit}' "$CONFIG_SWIFT" | tr '\n' ' ' | sed 's/ $//')"
documented_keys="$(sed -n 's/^keys //p' <<<"$block")"
[[ -n "$expected_keys" ]] || fail "cannot read the ConfigKey cases from Config.swift"
[[ "$documented_keys" == "$expected_keys" ]] || fail "keys differ: reference has '$documented_keys', ConfigKey has '$expected_keys'"

# Every key must appear in the reference's table.
for key in $expected_keys; do
    grep -q "\`$key\`" "$REFERENCE" || fail "key $key is not described in $REFERENCE"
done

# Ranges and defaults.
while read -r _ name lo hi _ dflt; do
    case "$name" in
        grace|batteryFloor|waitingPatience|lidHoldCapHours) ;;
        *) fail "unknown range key $name in the block"; continue ;;
    esac
    want="$(swift_range "${name}Range")"
    [[ "$lo $hi" == "$want" ]] || fail "$name range: reference says '$lo $hi', Swift says '$want'"
    swift_dflt="$(swift_default "$name")"
    [[ "$dflt" == "$swift_dflt" ]] || fail "$name default: reference says '$dflt', Swift says '$swift_dflt'"
done < <(grep '^range ' <<<"$block")
for name in grace batteryFloor waitingPatience lidHoldCapHours; do
    grep -q "^range $name " <<<"$block" || fail "no range line for $name in the block"
done

# List limits.
max_names="$(sed -n 's/.*static let maxCustomAgentNames = \([0-9][0-9]*\).*/\1/p' "$SETTINGS_SWIFT")"
max_roots_total="$(sed -n 's/.*static let maxClaudeRoots = \([0-9][0-9]*\).*/\1/p' "$BASICS")"
[[ "$(sed -n 's/^max customAgentNames //p' <<<"$block")" == "$max_names" ]] \
    || fail "customAgentNames max: reference says '$(sed -n 's/^max customAgentNames //p' <<<"$block")', Swift says '$max_names'"
[[ "$(sed -n 's/^max extraClaudeRoots //p' <<<"$block")" == "$((max_roots_total - 1))" ]] \
    || fail "extraClaudeRoots max: reference says '$(sed -n 's/^max extraClaudeRoots //p' <<<"$block")', Swift says '$((max_roots_total - 1))'"

# Frontmatter.
frontmatter="$(awk 'NR==1 && $0=="---"{on=1; next} on && $0=="---"{exit} on' "$SKILL_DIR/SKILL.md")"
[[ -n "$frontmatter" ]] || fail "SKILL.md has no frontmatter"
name="$(sed -n 's/^name: *//p' <<<"$frontmatter")"
description="$(sed -n 's/^description: *//p' <<<"$frontmatter")"
[[ "$name" == "$(basename "$SKILL_DIR")" ]] || fail "frontmatter name '$name' is not the folder name '$(basename "$SKILL_DIR")'"
[[ -n "$description" ]] || fail "frontmatter has no description"
if [[ ${#description} -gt 1024 ]]; then fail "description is ${#description} characters, at most 1024"; fi

if [[ $failures -gt 0 ]]; then exit 1; fi
echo "skill check: ok"
