#!/bin/bash
# Checks the two Claude Code manifests and the skill they point to, with jq only (no Claude Code,
# no build, no macOS tools), so a cheap Linux runner can run it.
#
#   scripts/check-manifests.sh [--root <dir>]   (--root: check another tree, used by the tests)
#
# - .claude-plugin/plugin.json: name, version, description, a `skills` list whose paths exist
#   and hold a SKILL.md with parseable frontmatter (name, description);
# - .claude-plugin/marketplace.json: name, owner, and plugins whose `source` exists;
# - neither file holds an absolute path.
# `claude plugin validate` is the fuller check and runs locally, not in CI.
set -euo pipefail

TREE="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${1:-}" == "--root" ]]; then TREE="$(cd "${2:?--root needs a folder}" && pwd)"; shift 2; fi
[[ $# -eq 0 ]] || { echo "usage: $0 [--root <dir>]" >&2; exit 2; }
command -v jq >/dev/null || { echo "manifest check: jq is required" >&2; exit 2; }

PLUGIN="$TREE/.claude-plugin/plugin.json"
MARKET="$TREE/.claude-plugin/marketplace.json"
failures=0
fail() { echo "manifest check: $*" >&2; failures=$((failures + 1)); }

for f in "$PLUGIN" "$MARKET"; do
    [[ -f "$f" ]] || { echo "manifest check: missing $f" >&2; exit 1; }
    jq -e . "$f" >/dev/null 2>&1 || { echo "manifest check: $f is not valid JSON" >&2; exit 1; }
done

# Absolute paths: any string value that starts with / or ~, or names a home folder.
for f in "$PLUGIN" "$MARKET"; do
    if jq -e '[.. | strings | select(test("^[/~]") or test("/Users/") or test("/home/"))] | length > 0' "$f" >/dev/null; then
        fail "$(basename "$f") holds an absolute or home path"
    fi
done

# plugin.json
for key in name version description; do
    jq -e --arg k "$key" '.[$k] | type == "string" and length > 0' "$PLUGIN" >/dev/null || fail "plugin.json has no $key"
done
jq -e '.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+")' "$PLUGIN" >/dev/null || fail "plugin.json version is not semantic"
jq -e '.skills | type == "array" and length > 0 and all(type == "string")' "$PLUGIN" >/dev/null || fail "plugin.json has no skills list"

frontmatter_ok() {
    # $1 = SKILL.md: opening and closing ---, a name and a description between them.
    local fm
    [[ "$(head -n 1 "$1")" == "---" ]] || return 1
    fm="$(awk 'NR==1{next} $0=="---"{exit} {print}' "$1")"
    grep -q '^name: *[^ ]' <<<"$fm" && grep -q '^description: *[^ ]' <<<"$fm" && awk 'NR>1 && $0=="---"{f=1} END{exit !f}' "$1"
}

while IFS= read -r path; do
    dir="$TREE/$path"
    if [[ ! -d "$dir" ]]; then fail "skills path $path does not exist"; continue; fi
    found=0
    for md in "$dir/SKILL.md" "$dir"/*/SKILL.md; do
        [[ -f "$md" ]] || continue
        found=1
        frontmatter_ok "$md" || fail "${md#"$TREE"/} has no parseable frontmatter (name and description)"
    done
    [[ $found -eq 1 ]] || fail "skills path $path holds no SKILL.md"
done < <(jq -r '.skills[]? // empty' "$PLUGIN")

# marketplace.json
for key in name; do
    jq -e --arg k "$key" '.[$k] | type == "string" and length > 0' "$MARKET" >/dev/null || fail "marketplace.json has no $key"
done
jq -e '.owner.name | type == "string" and length > 0' "$MARKET" >/dev/null || fail "marketplace.json has no owner.name"
jq -e '.plugins | type == "array" and length > 0' "$MARKET" >/dev/null || fail "marketplace.json has no plugins"
while IFS= read -r source; do
    [[ -e "$TREE/$source" ]] || fail "marketplace plugin source $source does not exist"
done < <(jq -r '.plugins[]? | .source | strings' "$MARKET")
jq -e --arg n "$(jq -r .name "$PLUGIN")" '[.plugins[]? | .name] | index($n) != null' "$MARKET" >/dev/null \
    || fail "marketplace.json does not list the plugin $(jq -r .name "$PLUGIN")"

if [[ $failures -gt 0 ]]; then exit 1; fi
echo "manifest check: ok"
