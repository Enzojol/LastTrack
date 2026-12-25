#!/bin/bash
# Tests scripts/check-safety-doc.sh and scripts/check-readme-parity.sh against copies in a
# temporary folder: no build, no Xcode, nothing outside the folder is touched.
set -euo pipefail
source "$(dirname "$0")/common.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# fresh_tree <name>: the files the safety check reads, plus the two READMEs; prints the path.
fresh_tree() {
    local dir="$WORK/$1"
    mkdir -p "$dir/docs" "$dir/.github/workflows" "$dir/scripts"
    cp "$ROOT/docs/SAFETY.md" "$dir/docs/"
    cp "$ROOT/.github/workflows/ci.yml" "$dir/.github/workflows/"
    cp "$ROOT/README.md" "$ROOT/README.fr.md" "$dir/"
    cp "$ROOT"/scripts/check-manifests.sh "$ROOT"/scripts/test-evals.sh "$ROOT"/scripts/test-guard-arm.sh "$dir/scripts/"
    (cd "$ROOT" && git ls-files Tests | while read -r f; do mkdir -p "$dir/$(dirname "$f")"; cp "$f" "$dir/$f"; done)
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

SAFETY="$ROOT/scripts/check-safety-doc.sh"
PARITY="$ROOT/scripts/check-readme-parity.sh"

t="$(fresh_tree clean)"
expect pass "safety doc passes on an unchanged tree"        "$SAFETY" --root "$t"
expect pass "README parity passes on the unchanged READMEs" "$PARITY" "$t/README.md" "$t/README.fr.md"

t="$(fresh_tree renamed-test)"
sed -i '' 's/cancelFromThePanelDisarms/cancelFromThePanelDisarmsX/' "$t/docs/SAFETY.md"
expect fail "a test name that does not exist fails"         "$SAFETY" --root "$t"

t="$(fresh_tree removed-test)"
sed -i '' 's/func cancelFromThePanelDisarms/func cancelFromThePanelDoesNothing/' "$t/Tests/LastTrackAppTests/AppStoreTests.swift"
expect fail "a test removed from the code fails"            "$SAFETY" --root "$t"

t="$(fresh_tree missing-file)"
rm "$t/Tests/LastTrackPowerTests/WatchdogTests.swift"
expect fail "a test file that does not exist fails"         "$SAFETY" --root "$t"

t="$(fresh_tree missing-job)"
sed -i '' 's/^  plugin-manifests:/  manifests-renamed:/' "$t/.github/workflows/ci.yml"
expect fail "a CI job that does not exist fails"            "$SAFETY" --root "$t"

t="$(fresh_tree no-rows)"
printf '# Safety\n\nNothing here.\n' > "$t/docs/SAFETY.md"
expect fail "a page without a table fails"                  "$SAFETY" --root "$t"

t="$(fresh_tree code)"
sed -i '' 's/^lasttrack status \[--json\]/lasttrack state [--json]/' "$t/README.fr.md"
expect fail "a changed command in one README fails"         "$PARITY" "$t/README.md" "$t/README.fr.md"

t="$(fresh_tree translated-comment)"
sed -i '' 's/etat de l.app/autre texte/; s/état de l.app/autre texte/' "$t/README.fr.md"
expect pass "a translated explanation does not fail"        "$PARITY" "$t/README.md" "$t/README.fr.md"

t="$(fresh_tree indented-line)"
sed -i '' 's|skills/lasttrack/scripts/guard-arm.sh|skills/lasttrack/guard-arm.sh|' "$t/README.fr.md"
expect fail "a changed indented line in a code block fails" "$PARITY" "$t/README.md" "$t/README.fr.md"

t="$(fresh_tree url)"
printf '\nSee https://example.com/only-here for more.\n' >> "$t/README.md"
expect fail "a URL in one README only fails"                "$PARITY" "$t/README.md" "$t/README.fr.md"

t="$(fresh_tree heading)"
printf '\n## One more section\n' >> "$t/README.md"
expect fail "a different number of sections fails"          "$PARITY" "$t/README.md" "$t/README.fr.md"

if [[ $failures -ne 0 ]]; then
    echo "$failures failed" >&2
    exit 1
fi
echo "all passed"
