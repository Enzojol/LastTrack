#!/bin/bash
# README.md and README.fr.md must say the same things in two languages. This checks what a
# translator can get wrong without noticing:
#   - the fenced code blocks hold the same commands, in the same order. The explanation after a
#     command (a `#` comment, or in the command tables the text that two or more spaces separate
#     from it; indentation is not such a gap) and comment-only lines are translated on purpose,
#     and so are the words inside <placeholders>, so none of them is compared;
#   - the set of URLs is the same;
#   - both have the same number of `## ` headings.
#
#   scripts/check-readme-parity.sh [<english> <french>]   (the two files; default: the READMEs)
set -euo pipefail
source "$(dirname "$0")/common.sh"

EN="${1:-$ROOT/README.md}"
FR="${2:-$ROOT/README.fr.md}"
[[ -f "$EN" && -f "$FR" ]] || { echo "readme parity: missing $EN or $FR" >&2; exit 1; }

failures=0
fail() { echo "readme parity: $*" >&2; failures=$((failures + 1)); }

# The commands between the fences, fences included: no comment-only line, nothing after a `#`
# comment or after a run of two spaces that follows text, placeholders emptied (`<duration>` and
# `<durée>` are the same), trailing blanks cut.
code_blocks() {
    awk '/^```/{inblock = !inblock; print; next} inblock && !/^[[:space:]]*#/{print}' "$1" \
        | sed -E -e 's/[[:space:]]+#.*$//' -e 's/([^[:space:]])[[:space:]]{2,}[^[:space:]].*$/\1/' -e 's/<[^>]*>/<>/g' -e 's/[[:space:]]+$//'
}
# Headings outside code blocks (a `## ` line in a shell block is a comment).
h2_count() { awk '/^```/{inblock = !inblock; next} !inblock && /^## /{n++} END{print n+0}' "$1"; }
# URLs, with trailing punctuation and closing brackets cut off, sorted and unique.
urls() { grep -Eo 'https?://[^][ )<>"`]+' "$1" | sed -E 's/[.,;:]+$//' | sort -u; }

if ! diff <(code_blocks "$EN") <(code_blocks "$FR") >/dev/null; then
    fail "the code blocks differ:"
    diff <(code_blocks "$EN") <(code_blocks "$FR") | head -20 >&2 || true
fi
if ! diff <(urls "$EN") <(urls "$FR") >/dev/null; then
    fail "the URLs differ (< only in $(basename "$EN"), > only in $(basename "$FR")):"
    diff <(urls "$EN") <(urls "$FR") | head -20 >&2 || true
fi
en_h2="$(h2_count "$EN")"
fr_h2="$(h2_count "$FR")"
[[ "$en_h2" == "$fr_h2" ]] || fail "$(basename "$EN") has $en_h2 '## ' headings, $(basename "$FR") has $fr_h2"

if [[ $failures -gt 0 ]]; then exit 1; fi
echo "readme parity: ok ($en_h2 sections)"
