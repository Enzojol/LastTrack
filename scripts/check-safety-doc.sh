#!/bin/bash
# Fails when docs/SAFETY.md names a test file, a test or a CI job that does not exist.
#
#   scripts/check-safety-doc.sh [--root <dir>]   (--root: check another tree, used by the tests)
#
# Each row of the table in docs/SAFETY.md is `| property | file | test | CI job |`. The file must
# exist. The test, unless it is `-`, must be declared in that file as `func <name>`. The CI job must
# be a job id of .github/workflows/ci.yml. It checks that the names exist, not that the tests pass.
set -euo pipefail

TREE="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${1:-}" == "--root" ]]; then TREE="$(cd "${2:?--root needs a folder}" && pwd)"; shift 2; fi
[[ $# -eq 0 ]] || { echo "usage: $0 [--root <dir>]" >&2; exit 2; }

DOC="$TREE/docs/SAFETY.md"
CI="$TREE/.github/workflows/ci.yml"
[[ -f "$DOC" && -f "$CI" ]] || { echo "safety doc: missing $DOC or $CI" >&2; exit 1; }

failures=0
fail() { echo "safety doc: $*" >&2; failures=$((failures + 1)); }

jobs="$(awk '/^jobs:/{on=1; next} on && /^  [A-Za-z0-9_-]+:/{sub(/^  /, ""); sub(/:.*/, ""); print}' "$CI")"
rows=0
while IFS='|' read -r _ property file test job _; do
    property="$(sed -E 's/^ +| +$//g' <<<"$property")"
    file="$(sed -E 's/^ +| +$//g' <<<"$file")"
    test="$(sed -E 's/^ +| +$//g' <<<"$test")"
    job="$(sed -E 's/^ +| +$//g' <<<"$job")"
    [[ "$property" == "Property" || "$property" =~ ^-+$ || -z "$property" ]] && continue
    rows=$((rows + 1))
    if [[ ! -f "$TREE/$file" ]]; then fail "'$property': no file $file"; continue; fi
    if [[ "$test" != "-" ]] && ! grep -Eq "func ${test}\\b" "$TREE/$file"; then fail "'$property': no func $test in $file"; fi
    grep -qxF "$job" <<<"$jobs" || fail "'$property': no CI job '$job' in ci.yml"
done < <(grep -E '^\|' "$DOC")

[[ $rows -gt 0 ]] || fail "no rows found in the table"
if [[ $failures -gt 0 ]]; then exit 1; fi
echo "safety doc: ok ($rows properties)"
