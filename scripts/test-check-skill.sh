#!/bin/bash
# Tests scripts/check-skill.sh and scripts/check-manifests.sh against copies of this tree in a
# temporary folder: no build, no Xcode, nothing outside the folder is touched.
set -euo pipefail
source "$(dirname "$0")/common.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# fresh_tree <name>: a copy of what the checks read; prints its path.
fresh_tree() {
    local dir="$WORK/$1"
    mkdir -p "$dir/Sources/LastTrackCore" "$dir/skill" "$dir/.claude-plugin"
    cp "$ROOT"/Sources/LastTrackCore/{Settings,Config,Basics}.swift "$dir/Sources/LastTrackCore/"
    cp -R "$ROOT/skill/lasttrack" "$dir/skill/"
    cp "$ROOT"/.claude-plugin/*.json "$dir/.claude-plugin/"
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

SKILL="$ROOT/scripts/check-skill.sh"
MANIFESTS="$ROOT/scripts/check-manifests.sh"
REF="skill/lasttrack/references/settings.md"
MD="skill/lasttrack/SKILL.md"

t="$(fresh_tree clean)"
expect pass "skill check passes on an unchanged tree"          "$SKILL" --root "$t"
expect pass "manifest check passes on an unchanged tree"       "$MANIFESTS" --root "$t"

t="$(fresh_tree range)"
sed -i '' 's/^range grace 0 3600/range grace 0 3601/' "$t/$REF"
expect fail "a changed range in the reference fails"           "$SKILL" --root "$t"

t="$(fresh_tree default)"
sed -i '' 's/^range batteryFloor 5 95 default 15/range batteryFloor 5 95 default 20/' "$t/$REF"
expect fail "a changed default in the reference fails"         "$SKILL" --root "$t"

t="$(fresh_tree swift-range)"
sed -i '' 's/batteryFloorRange = 5\.\.\.95/batteryFloorRange = 5...90/' "$t/Sources/LastTrackCore/Settings.swift"
expect fail "a changed range in the Swift source fails"        "$SKILL" --root "$t"

t="$(fresh_tree key)"
sed -i '' 's/^keys endAction /keys /' "$t/$REF"
expect fail "a missing key in the reference fails"             "$SKILL" --root "$t"

t="$(fresh_tree name)"
sed -i '' 's/^name: lasttrack$/name: other/' "$t/$MD"
expect fail "a skill name that is not the folder name fails"   "$SKILL" --root "$t"

t="$(fresh_tree long)"
{ printf -- '---\nname: lasttrack\ndescription: '; head -c 1100 /dev/zero | tr '\0' 'a'; printf '\n---\n\n# x\n'; } > "$t/$MD"
expect fail "a description over 1024 characters fails"         "$SKILL" --root "$t"

t="$(fresh_tree abs-path)"
sed -i '' 's#"\./skill/"#"/Users/someone/skill/"#' "$t/.claude-plugin/plugin.json"
expect fail "an absolute path in plugin.json fails"            "$MANIFESTS" --root "$t"

t="$(fresh_tree missing-skills)"
sed -i '' 's#"\./skill/"#"./nowhere/"#' "$t/.claude-plugin/plugin.json"
expect fail "a skills path that does not exist fails"          "$MANIFESTS" --root "$t"

t="$(fresh_tree no-version)"
sed -i '' '/"version"/d' "$t/.claude-plugin/plugin.json"
expect fail "a plugin.json without a version fails"            "$MANIFESTS" --root "$t"

t="$(fresh_tree bad-frontmatter)"
sed -i '' '1d' "$t/$MD"
expect fail "a SKILL.md without frontmatter fails"             "$MANIFESTS" --root "$t"

t="$(fresh_tree bad-source)"
sed -i '' 's#"source": "\./"#"source": "./gone"#' "$t/.claude-plugin/marketplace.json"
expect fail "a marketplace source that does not exist fails"   "$MANIFESTS" --root "$t"

if [[ $failures -ne 0 ]]; then
    echo "$failures failed" >&2
    exit 1
fi
echo "all passed"
