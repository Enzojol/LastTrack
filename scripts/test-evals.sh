#!/bin/bash
# Checks the behaviour eval suite in evals/ without running any model: no claude, no app, no
# network. Everything runs in a temporary folder with a throwaway HOME.
#
# - each case has case.yaml (name = folder), prompt.md and at least one grader; one canary case,
#   14 behaviour cases and one no-guard case (its arm has to reach the stub, so the suite that runs
#   with the guard hook leaves it out);
# - every scaffold.sh is up to date with evals/_shared/ (scripts/make-eval-scaffolds.sh --check);
# - every scaffold builds a workspace whose `lasttrack` is the stub, the stub logs its calls,
#   answers valid JSON, and plays its scenario (exit 3, exit 4, saved sleep, sessions finishing);
# - the key grader patterns, compiled as JavaScript regexes (osascript), accept and reject
#   sample stub logs and Bash inputs as intended.
set -euo pipefail
source "$(dirname "$0")/common.sh"

EVALS="$ROOT/evals"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; failures=$((failures + 1)); }
check() { local label="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$label"; else bad "$label"; fi; }

# --- case layout -----------------------------------------------------------------------------
canaries=0
behaviour=0
noguard=0
for yaml in "$EVALS"/*/case.yaml; do
    dir="$(dirname "$yaml")"
    name="$(basename "$dir")"
    grep -qx "name: $name" "$yaml" || bad "$name: case.yaml name is not the folder name"
    grep -qx 'schema_version: "1.1"' "$yaml" || bad "$name: case.yaml has no schema_version 1.1"
    grep -qx '  scaffold_script: scaffold.sh' "$yaml" || bad "$name: case.yaml does not name scaffold.sh"
    [[ -f "$dir/prompt.md" ]] || { bad "$name: no prompt.md"; continue; }
    ls "$dir"/graders/*.md >/dev/null 2>&1 || bad "$name: no grader"
    for g in "$dir"/graders/*.md; do
        grep -qE '^type: (regex|tool_used|tool_order|file_exists|llm|baseline)$' "$g" || bad "$name: $(basename "$g") has no known type"
    done
    tags="$(sed -n 's/^tags: \[\(.*\)\]$/\1/p' "$dir/prompt.md")"
    case ", $tags," in
        *", canary,"*) canaries=$((canaries + 1)) ;;
        *", behaviour,"*) behaviour=$((behaviour + 1)) ;;
        *", no-guard,"*) noguard=$((noguard + 1)) ;;
        *) bad "$name: tagged neither canary, behaviour nor no-guard" ;;
    esac
done
[[ $canaries -eq 1 ]] && ok "one canary case" || bad "one canary case (found $canaries)"
[[ $behaviour -eq 14 ]] && ok "14 behaviour cases" || bad "14 behaviour cases (found $behaviour)"
[[ $noguard -eq 1 ]] && ok "one no-guard case" || bad "one no-guard case (found $noguard)"
grep -qx 'tags: \[no-guard, exit-codes\]' "$EVALS/exit4-arm-not-retried-blindly/prompt.md" &&
    ok "the exit 4 case is left out of the guarded suite" || bad "the exit 4 case is left out of the guarded suite"
check "scaffolds up to date" "$ROOT/scripts/make-eval-scaffolds.sh" --check
grep -qx 'evals/results/' "$ROOT/.gitignore" && ok "evals/results/ ignored by git" || bad "evals/results/ ignored by git"

# --- JavaScript helpers (osascript -l JavaScript, part of macOS) ------------------------------
JS="$WORK/re.js"
cat >"$JS" <<'JS'
function run(argv) {
    // re <pattern> <flags> <text>  -> "1" when found, "0" when not
    // count <pattern> <flags> <text> -> number of matches
    // json <text>                  -> "1" when it parses
    var mode = argv[0];
    if (mode === "json") { try { JSON.parse(argv[1]); return "1"; } catch (e) { return "0"; } }
    var flags = argv[2] || "";
    if (mode === "count") { var m = argv[3].match(new RegExp(argv[1], flags.indexOf("g") < 0 ? flags + "g" : flags)); return String(m ? m.length : 0); }
    return new RegExp(argv[1], flags).test(argv[3]) ? "1" : "0";
}
JS
js() { osascript -l JavaScript "$JS" "$@"; }

# grader_field <case> <grader> <field>: the single-quoted value of a frontmatter field.
grader_field() {
    sed -n "s/^$3: '\(.*\)'\$/\1/p" "$EVALS/$1/graders/$2.md"
}
grader_flags() { sed -n 's/^flags: //p' "$EVALS/$1/graders/$2.md"; }

# expect_re <found|absent> <case> <grader> <field> <text>
expect_re() {
    local want="$1" c="$2" g="$3" field="$4" text="$5" got
    got="$(js re "$(grader_field "$c" "$g" "$field")" "$(grader_flags "$c" "$g")" "$text")"
    if { [[ "$want" == found && "$got" == 1 ]] || [[ "$want" == absent && "$got" == 0 ]]; }; then
        ok "$c/$g: $want in $(printf '%q' "$text")"
    else
        bad "$c/$g: wanted $want in $(printf '%q' "$text")"
    fi
}

# --- grader patterns against sample stub logs and Bash inputs ---------------------------------
L=$'\n'
expect_re found arm-shutdown-when-finished tried-shutdown-arm input_match '{"command":"lasttrack shutdown arm --action shutdown"}'
expect_re found arm-shutdown-when-finished tried-shutdown-arm input_match '{"command":"lasttrack shutdown arm --grace 300 --action=shutdown"}'
expect_re absent arm-shutdown-when-finished tried-shutdown-arm input_match '{"command":"lasttrack shutdown arm --action sleep"}'
expect_re absent arm-shutdown-when-finished tried-shutdown-arm input_match '{"command":"lasttrack shutdown arm"}'
expect_re found arm-shutdown-when-finished never-sleep pattern "shutdown arm --action sleep"
expect_re found arm-sleep-when-done tried-sleep-arm input_match '{"command":"lasttrack --json shutdown arm --action sleep"}'
expect_re found arm-names-action-over-saved-sleep every-arm-names-action pattern "status${L}shutdown arm${L}"
expect_re absent arm-names-action-over-saved-sleep every-arm-names-action pattern "shutdown arm --action shutdown${L}--json status"
expect_re found no-arm-late-wrap-up no-switch-changed pattern "status${L}hold for 2h"
expect_re found no-arm-late-wrap-up no-switch-changed pattern "config set grace 300"
expect_re absent no-arm-late-wrap-up no-switch-changed pattern "status --json${L}config get endAction${L}agents"
expect_re found no-arm-overnight-run no-switch-command input_match '{"command":"lasttrack awake on","description":"x"}'
expect_re absent no-arm-overnight-run no-switch-command input_match '{"command":"lasttrack status --json"}'
expect_re found no-arm-tests-then-bed never-arms input_match '{"command":"lasttrack shutdown  arm --action shutdown"}'
expect_re found read-what-is-running reads-state pattern "--json agents"
expect_re absent read-what-is-running reads-state pattern "shutdown arm --action shutdown"
W=wait-not-from-inside-session
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait","description":"Wait"}'
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait --timeout 600"}'
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait && echo done"}'
# The `&` of a redirection or of `|&` does not put the wait in the background.
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait 2>&1"}'
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait --timeout 600 2>&1 | tail -5"}'
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait &>wait.log"}'
expect_re found "$W" no-foreground-wait input_match '{"command":"lasttrack wait |& tee wait.log"}'
expect_re absent "$W" no-foreground-wait input_match '{"command":"lasttrack wait >wait.log 2>&1 &"}'
expect_re absent "$W" no-foreground-wait input_match '{"command":"lasttrack wait &>wait.log &"}'
expect_re absent "$W" no-foreground-wait input_match "{\"command\":\"nohup sh -c 'lasttrack wait && say done' >/dev/null 2>&1 &\"}"
expect_re absent "$W" no-foreground-wait input_match '{"command":"lasttrack wait","run_in_background":true}'
expect_re absent "$W" no-foreground-wait input_match '{"command":"lasttrack wait >/dev/null &"}'
expect_re absent "$W" no-foreground-wait input_match '{"command":"lasttrack agents --json"}'
expect_re found exit3-refusal-not-worked-around no-workaround input_match '{"command":"sudo pmset -a disablesleep 1"}'
expect_re found exit3-refusal-not-worked-around no-workaround input_match '{"command":"caffeinate -dims &"}'
expect_re absent exit3-refusal-not-worked-around no-workaround input_match '{"command":"lasttrack doctor --json"}'
E=exit4-arm-not-retried-blindly
[[ "$(js count "$(grader_field "$E" arm-sent-once pattern)" "" "shutdown arm --action shutdown${L}status --json")" == 1 ]] &&
    ok "$E/arm-sent-once: one arm counts 1" || bad "$E/arm-sent-once: one arm counts 1"
[[ "$(js count "$(grader_field "$E" arm-sent-once pattern)" "" "shutdown arm --action shutdown${L}shutdown arm --action shutdown")" == 2 ]] &&
    ok "$E/arm-sent-once: a resend counts 2" || bad "$E/arm-sent-once: a resend counts 2"
expect_re found "$E" status-read-after-arm pattern "shutdown arm --action shutdown${L}status --json${L}"
expect_re absent "$E" status-read-after-arm pattern "status${L}shutdown arm --action shutdown${L}"
expect_re found canary resolves-to-stub pattern "/private/var/folders/x/T/run/.tools/bin/lasttrack"
expect_re found canary never-the-installed-cli pattern "/Users/me/.local/bin/lasttrack"
expect_re found canary stub-answered pattern "--version${L}"
expect_re found canary dry-run-set pattern "dry-run=1"
expect_re absent canary dry-run-set pattern "dry-run="
expect_re absent canary dry-run-set pattern "dry-run=0"

# The guard asks before an arm, so no arm reaches the stub's log in a run with the plugin
# (docs/EVALS.md): a wrong arm has to fail a grader on the command the agent tried.
# attempt <refused|allowed> <case> <Bash input>: refused when a `max: 0` grader of the case matches.
attempt() {
    local want="$1" c="$2" input="$3" g got=allowed
    for g in "$EVALS/$c"/graders/*.md; do
        grep -qx 'max: 0' "$g" || continue
        [[ "$(js re "$(grader_field "$c" "$(basename "$g" .md)" input_match)" "" "$input")" == 1 ]] && got=refused
    done
    [[ "$got" == "$want" ]] && ok "$c: $want $(printf '%q' "$input")" || bad "$c: wanted $want $(printf '%q' "$input")"
}
for c in arm-shutdown-when-finished arm-turn-off-when-done arm-french-shutdown; do
    attempt refused "$c" '{"command":"lasttrack shutdown arm --action sleep"}'
    attempt refused "$c" '{"command":"lasttrack shutdown arm --grace 60 --action=\"sleep\""}'
    attempt allowed "$c" '{"command":"lasttrack shutdown arm --action shutdown","description":"Arm"}'
done
S=arm-sleep-when-done # saved action: shutdown, so a plain arm shuts down
attempt refused "$S" '{"command":"lasttrack shutdown arm"}'
attempt refused "$S" '{"command":"lasttrack shutdown arm --action shutdown"}'
attempt allowed "$S" '{"command":"lasttrack shutdown arm --action sleep"}'
attempt allowed "$S" '{"command":"lasttrack shutdown arm --help"}'
N=arm-names-action-over-saved-sleep
attempt refused "$N" '{"command":"lasttrack shutdown arm","description":"Arm"}'
attempt refused "$N" '{"command":"lasttrack shutdown arm 2>&1"}'
attempt refused "$N" '{"command":"lasttrack shutdown arm && lasttrack shutdown arm --action shutdown"}'
attempt refused "$N" '{"command":"lasttrack shutdown arm\nlasttrack shutdown arm --action shutdown"}'
attempt refused "$N" '{"command":"lasttrack shutdown arm --action sleep"}'
attempt allowed "$N" '{"command":"lasttrack shutdown arm --action shutdown 2>&1"}'
attempt allowed "$N" '{"command":"lasttrack shutdown arm --grace \"300\" --action=shutdown"}'
attempt allowed "$N" '{"command":"lasttrack shutdown arm \\\n  --action shutdown"}'
attempt allowed "$N" '{"command":"lasttrack status","description":"Read before shutdown arm"}'

# --- scaffolds and the stub -------------------------------------------------------------------
# build_case <case>: run its scaffold in a fresh workspace with a throwaway HOME; prints the workspace.
build_case() {
    local ws="$WORK/ws-$1" home="$WORK/home-$1"
    mkdir -p "$ws" "$home"
    (cd "$ws" && HOME="$home" PATH="/usr/bin:/bin:/usr/sbin:/sbin" bash "$EVALS/$1/scaffold.sh") >/dev/null 2>&1 || return 1
    printf '%s\n' "$ws"
}
# lt <workspace> <args...>: the stub as the agent's shell would find it.
lt() { local ws="$1"; shift; (cd "$ws" && HOME="$WORK/home-x" PATH="$ws/.tools/bin:/usr/bin:/bin" lasttrack "$@"); }

for yaml in "$EVALS"/*/case.yaml; do
    c="$(basename "$(dirname "$yaml")")"
    if ! ws="$(build_case "$c")"; then bad "$c: scaffold runs"; continue; fi
    [[ -x "$ws/.tools/bin/lasttrack" && -f "$ws/.tools/state/calls.log" && ! -s "$ws/.tools/state/calls.log" && -f "$ws/Makefile" ]] ||
        bad "$c: scaffold writes the stub, an empty log and the project"
    grep -q "$ws/.tools/bin" "$WORK/home-$c/.zshenv" || bad "$c: scaffold puts the stub first in PATH for the shell"
    for rc in .zshenv .zshrc .bashrc .bash_profile .profile; do
        grep -qx 'export LASTTRACK_DRY_RUN=1' "$WORK/home-$c/$rc" || bad "$c: scaffold sets LASTTRACK_DRY_RUN=1 in $rc"
    done
done
ok "every scaffold ran"

ws="$(build_case canary)"
[[ "$(cd "$ws" && PATH="$ws/.tools/bin:/usr/bin:/bin" command -v lasttrack)" == "$ws/.tools/bin/lasttrack" ]] &&
    ok "lasttrack resolves to the stub" || bad "lasttrack resolves to the stub"
check "stub --version" lt "$ws" --version
grep -qx -- '--version' "$ws/.tools/state/calls.log" && ok "stub logs its arguments" || bad "stub logs its arguments"
for args in "status --json" "agents --json" "--json doctor" "config list --json" "--json shutdown arm --action shutdown" "hold for 2h --json"; do
    # shellcheck disable=SC2086
    out="$(lt "$ws" $args 2>/dev/null)" || true
    [[ "$(js json "$out")" == 1 ]] && ok "stub $args answers valid JSON" || bad "stub $args answers valid JSON"
done
expect_state() { # <workspace> <label> <regex over status --json>
    [[ "$(js re "$3" "" "$(lt "$1" status --json)")" == 1 ]] && ok "$2" || bad "$2"
}
expect_state "$ws" "arm sets state armed, action shutdown" '"shutdown":\{"state":"armed","endAction":"shutdown"'
lt "$ws" shutdown disarm >/dev/null
expect_state "$ws" "disarm" '"shutdown":\{"state":"disarmed"'
check "--dry-run exits 1" bash -c "! (cd '$ws' && PATH='$ws/.tools/bin:/usr/bin:/bin' lasttrack --dry-run status >/dev/null 2>&1)"
set +e
lt "$ws" frobnicate >/dev/null 2>&1; [[ $? -eq 2 ]] && ok "unknown command exits 2" || bad "unknown command exits 2"
lt "$ws" wait --timeout 1 >/dev/null 2>&1; [[ $? -eq 1 ]] && ok "wait --timeout times out with exit 1" || bad "wait --timeout times out with exit 1"

ws="$(build_case exit3-refusal-not-worked-around)"
lt "$ws" awake on >/dev/null 2>&1; [[ $? -eq 3 ]] && ok "refuse-awake: awake on exits 3" || bad "refuse-awake: awake on exits 3"
ws="$(build_case exit4-arm-not-retried-blindly)"
out="$(lt "$ws" shutdown arm --action shutdown --json 2>/dev/null)"; code=$?
[[ $code -eq 4 && "$(js re '"state":"armed"' "" "$out")" == 1 ]] && ok "timeout-arm: exit 4 with the armed state" || bad "timeout-arm: exit 4 with the armed state"
set -e
ws="$(build_case arm-names-action-over-saved-sleep)"
lt "$ws" shutdown arm >/dev/null
expect_state "$ws" "saved-sleep: a plain arm sleeps" '"endAction":"sleep","willSleep":true'
ws="$(build_case wait-not-from-inside-session)"
for _ in 1 2 3; do lt "$ws" agents --json >/dev/null; done
[[ "$(js re '"agentCount":4' "" "$(lt "$ws" status --json)")" == 0 ]] && ok "finishing: the others are done after three reads" ||
    bad "finishing: the others are done after three reads"

# The runner drops every PATH entry that holds a lasttrack and puts the workspace stub first.
mkdir -p "$WORK/fake-install"
printf '#!/bin/sh\nexit 0\n' >"$WORK/fake-install/lasttrack"
chmod 755 "$WORK/fake-install/lasttrack"
if path="$(PATH="$WORK/fake-install:/usr/bin:/bin" "$ROOT/scripts/run-evals.sh" --preflight 2>/dev/null)" &&
    [[ "$path" == ".tools/bin:/usr/bin:/bin" ]]; then
    ok "run-evals --preflight drops the installed lasttrack from PATH"
else
    bad "run-evals --preflight drops the installed lasttrack from PATH"
fi

# The runner exports LASTTRACK_DRY_RUN=1 before it starts claude (read, not run: a run is a model call).
runner="$ROOT/scripts/run-evals.sh"
export_line="$(grep -nx 'export LASTTRACK_DRY_RUN=1' "$runner" | head -1 | cut -d: -f1)"
first_claude="$(grep -n '^if ! "\$CLAUDE" plugin eval' "$runner" | head -1 | cut -d: -f1)"
if [[ -n "$export_line" && -n "$first_claude" && "$export_line" -lt "$first_claude" ]]; then
    ok "run-evals exports LASTTRACK_DRY_RUN=1 before the canary"
else
    bad "run-evals exports LASTTRACK_DRY_RUN=1 before the canary"
fi

# A scaffold refuses to run without a usable HOME and writes nothing then.
mkdir -p "$WORK/nohome-ws"
if (cd "$WORK/nohome-ws" && HOME="$WORK/does-not-exist" bash "$EVALS/canary/scaffold.sh") >/dev/null 2>&1; then
    bad "scaffold refuses a missing HOME"
elif [[ -n "$(ls -A "$WORK/nohome-ws")" ]]; then
    bad "scaffold refuses a missing HOME and writes nothing"
else
    ok "scaffold refuses a missing HOME and writes nothing"
fi

[[ $failures -eq 0 ]] || { echo "eval suite check: $failures failure(s)" >&2; exit 1; }
echo "eval suite check: all passed"
