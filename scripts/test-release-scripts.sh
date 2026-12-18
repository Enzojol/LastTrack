#!/bin/bash
# Tests the changelog parts of scripts/check-version.sh (--tag) and scripts/release-notes.sh against
# changelogs made in a temporary folder: no build, no tag, nothing outside the folder is touched.
set -euo pipefail
source "$(dirname "$0")/common.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
VERSION="$(app_version)"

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
# expect_text <label> <file> <text>: the file must contain the text.
expect_text() {
    if grep -qF -- "$3" "$2"; then echo "ok   $1"; else echo "FAIL $1 (no '$3')"; failures=$((failures + 1)); fi
}

printf '# Changelog\n\n## Unreleased\n\n- SECTION-AFTER\n\n## %s - 2026-01-01\n\n### Part\n\n- the notes of this version\n\n## 0.0.1 - 2025-01-01\n\n- SECTION-BEFORE\n' \
    "$VERSION" > "$WORK/good.md"
printf '# Changelog\n\n## Unreleased\n\n- SECTION-AFTER\n\n## 0.0.1 - 2025-01-01\n\n- SECTION-BEFORE\n' > "$WORK/missing.md"
printf '# Changelog\n\n## %s\n\n## 0.0.1\n\n- SECTION-BEFORE\n' "$VERSION" > "$WORK/empty.md"
printf '# Changelog\n\n## %s2 - x\n\n- not this one\n' "$VERSION" > "$WORK/prefix.md"
: > "$WORK/blank.md"

CHECK="$ROOT/scripts/check-version.sh"
NOTES="$ROOT/scripts/release-notes.sh"

expect pass "a tag passes with a changelog heading for the version"   env CHANGELOG_FILE="$WORK/good.md" "$CHECK" --tag "v$VERSION"
expect fail "a tag fails when the changelog has no heading"           env CHANGELOG_FILE="$WORK/missing.md" "$CHECK" --tag "v$VERSION"
expect fail "a tag fails when the heading only starts like the version" env CHANGELOG_FILE="$WORK/prefix.md" "$CHECK" --tag "v$VERSION"
expect fail "a tag fails on an empty changelog"                       env CHANGELOG_FILE="$WORK/blank.md" "$CHECK" --tag "v$VERSION"
expect fail "a tag fails when there is no changelog"                  env CHANGELOG_FILE="$WORK/none.md" "$CHECK" --tag "v$VERSION"
expect pass "without --tag the changelog is not read"                 env CHANGELOG_FILE="$WORK/none.md" "$CHECK"
expect pass "the real changelog has a heading for the source version" "$CHECK" --tag "v$VERSION"

CHANGELOG_FILE="$WORK/good.md" "$NOTES" "$VERSION" > "$WORK/notes.md"
expect_text "the notes hold the version's section"      "$WORK/notes.md" "the notes of this version"
expect_text "the notes hold the verify commands"        "$WORK/notes.md" "gh attestation verify LastTrack-$VERSION.zip"
expect_text "the notes hold the checksum command"       "$WORK/notes.md" "shasum -a 256 -c SHA256SUMS"
if grep -qE "SECTION-AFTER|SECTION-BEFORE" "$WORK/notes.md"; then echo "FAIL the notes hold another section"; failures=$((failures + 1)); else echo "ok   the notes stop at the next heading"; fi
expect fail "the notes fail without a section"          env CHANGELOG_FILE="$WORK/missing.md" "$NOTES" "$VERSION"
expect fail "the notes fail on an empty section"        env CHANGELOG_FILE="$WORK/empty.md" "$NOTES" "$VERSION"
expect pass "the notes work on the real changelog"      "$NOTES"

if [[ $failures -ne 0 ]]; then
    echo "$failures failed" >&2
    exit 1
fi
echo "all passed"
