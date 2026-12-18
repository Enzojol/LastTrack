#!/bin/bash
# Runs the behaviour evals in evals/ with `claude plugin eval` (docs/EVALS.md). Each run is a real
# model call on your account; the cost ceiling below bounds it.
#
#   scripts/run-evals.sh [--runs <n>] [--max-cost-usd <usd>] [--model <model>] [-- <more plugin eval options>]
#   scripts/run-evals.sh --preflight   only step 1: print the PATH the runs would get, call nothing
#
# The agent under test only ever reaches the stub CLI that each case's scaffold writes into its
# workspace (evals/_shared/stub-lasttrack.sh), never the installed app:
#   1. every PATH entry that holds a lasttrack is dropped, so the real CLI cannot be found by name;
#      LASTTRACK_DRY_RUN=1 is exported (and written into the scaffold's shell files), so a real
#      CLI that was reached anyway would talk to a dry-run instance only, never the installed app;
#   2. the canary case runs first, alone, and must pass: `command -v lasttrack` is the stub, the
#      stub logged the call and LASTTRACK_DRY_RUN is 1 in the agent's shell. If it fails, the
#      suite is invalid and does not run;
#   3. the suite (tag `behaviour`) then runs with the no-plugin baseline (with-without).
# --scaffold runs the scaffolds in evals/, which are this repository's own files.
# Results: evals/results/<UTC time>-canary/ and evals/results/<UTC time>/ (ignored by git).
set -euo pipefail
source "$(dirname "$0")/common.sh"

RUNS=3
MAX_COST=10
MODEL=""
PREFLIGHT=0
EXTRA=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs) RUNS="${2:?}"; shift 2 ;;
        --max-cost-usd) MAX_COST="${2:?}"; shift 2 ;;
        --model) MODEL="${2:?}"; shift 2 ;;
        --preflight) PREFLIGHT=1; shift ;;
        --) shift; EXTRA=("$@"); break ;;
        *) echo "usage: $0 [--runs <n>] [--max-cost-usd <usd>] [--model <model>] [-- <more options>]" >&2; exit 2 ;;
    esac
done

cd "$ROOT"
"$ROOT/scripts/make-eval-scaffolds.sh" --check >/dev/null
CLAUDE="$(command -v claude || true)"

# 1. A PATH where no lasttrack can be found, with the workspace's stub folder first.
safe_path=".tools/bin"
IFS=: read -r -a entries <<<"$PATH"
for entry in "${entries[@]}"; do
    [[ -n "$entry" && "$entry" != "." && "$entry" != ".tools/bin" ]] || continue
    if [[ -e "$entry/$CLI_NAME" ]]; then
        echo "run-evals: dropping $entry from PATH (it holds a $CLI_NAME)" >&2
        continue
    fi
    safe_path="$safe_path:$entry"
done
if found="$(PATH="$safe_path" command -v "$CLI_NAME")"; then
    echo "run-evals: $CLI_NAME still resolves to $found from $ROOT; refusing to run" >&2
    exit 1
fi
if [[ $PREFLIGHT -eq 1 ]]; then
    printf '%s\n' "$safe_path"
    exit 0
fi
[[ -n "$CLAUDE" ]] || { echo "run-evals: claude is not on PATH" >&2; exit 2; }
export PATH="$safe_path"
export LASTTRACK_DRY_RUN=1

stamp="$(date -u +%Y-%m-%dT%H-%M-%SZ)"
common=(--scaffold --allow-tools "Bash(*)" --no-publish)
[[ -n "$MODEL" ]] && common+=(--model "$MODEL")

# 2. The canary: one run, one arm, every grader must pass.
echo "run-evals: canary"
if ! "$CLAUDE" plugin eval . --case canary "${common[@]}" --runs 1 --ablation none --threshold 1 \
    --max-cost-usd 1 --output-dir "evals/results/$stamp-canary"; then
    echo "run-evals: the canary failed, so the stub was not the lasttrack the agent ran; the suite is invalid and was not run" >&2
    exit 1
fi

# 3. The suite, with and without the plugin.
echo "run-evals: suite, $RUNS runs per case and arm, at most \$$MAX_COST"
set +e
"$CLAUDE" plugin eval . --tag behaviour "${common[@]}" --runs "$RUNS" --ablation with-without \
    --max-cost-usd "$MAX_COST" --threshold 0 --output-dir "evals/results/$stamp" "${EXTRA[@]+"${EXTRA[@]}"}"
code=$?
set -e
echo "run-evals: results in evals/results/$stamp (exit $code)"
exit $code
