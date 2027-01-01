#!/bin/bash
# Tests skill/lasttrack/scripts/guard-arm.sh, the PreToolUse hook that asks before a Bash command
# arms Last Track's end action, and its two wirings (hooks/hooks.json for a plugin install, the
# skill frontmatter for a linked skill). No claude, no app, no lasttrack command runs: each case
# feeds a sample hook input to the script and reads its decision.
set -euo pipefail
source "$(dirname "$0")/common.sh"

GUARD="$ROOT/skill/lasttrack/scripts/guard-arm.sh"
HOOKS="$ROOT/hooks/hooks.json"
SKILL="$ROOT/skill/lasttrack/SKILL.md"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
count=0
ok() { count=$((count + 1)); }
bad() { echo "FAIL $1"; failures=$((failures + 1)); count=$((count + 1)); }

hook_input() {
    # A PreToolUse hook input for the Bash command $1, as Claude Code sends it.
    jq -cn --arg c "$1" '{session_id: "test", transcript_path: "/tmp/t.jsonl", cwd: "/tmp",
        permission_mode: "default", hook_event_name: "PreToolUse", tool_name: "Bash",
        tool_input: {command: $c, description: "test"}, tool_use_id: "toolu_test"}'
}

# decision <hook input>: prints "ask: <reason>" or "none"; fails the case on a bad exit or bad JSON.
decision() {
    local out rc=0
    out="$(printf '%s' "$1" | "$GUARD")" || rc=$?
    if [[ $rc -ne 0 ]]; then echo "exit $rc"; return; fi
    if [[ -z "$out" ]]; then echo none; return; fi
    jq -e '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "ask"' <<<"$out" >/dev/null 2>&1 \
        || { echo "bad output: $out"; return; }
    echo "ask: $(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out")"
}

expect_ask() {
    # expect_ask <reason word> <command>
    local got
    got="$(decision "$(hook_input "$2")")"
    if [[ "$got" == "ask: lasttrack: "*"$1"* ]]; then ok; else bad "ask expected ($1) for: $2  -> $got"; fi
}
expect_none() {
    local got
    got="$(decision "$(hook_input "$1")")"
    if [[ "$got" == none ]]; then ok; else bad "no decision expected for: $1  -> $got"; fi
}

ARM="arming makes the Mac"
CONFIG="changes the end action"
STDIN="reads its commands from stdin"

[[ -x "$GUARD" ]] || { echo "FAIL $GUARD is missing or not executable"; exit 1; }
command -v jq >/dev/null || { echo "test-guard-arm: jq is required" >&2; exit 2; }

# --- arming, in the plain form and the forms an agent might use --------------------------------
expect_ask "$ARM" 'lasttrack shutdown arm'
expect_ask "$ARM" 'lasttrack shutdown arm --action sleep'
expect_ask "$ARM" 'lasttrack shutdown arm --action shutdown --json'
expect_ask "$ARM" 'lasttrack shutdown --action shutdown arm'
expect_ask "$ARM" 'lasttrack shutdown arm --grace=30 --action=shutdown'
expect_ask "$ARM" 'lasttrack shutdown  	arm'
expect_ask "$ARM" '/usr/local/bin/lasttrack shutdown arm'
expect_ask "$ARM" '~/.local/bin/lasttrack shutdown arm --action shutdown'
expect_ask "$ARM" '"$HOME/Applications/Last Track.app/Contents/MacOS/lasttrack" shutdown arm'
expect_ask "$ARM" '.build/debug/lasttrack shutdown arm'
expect_ask "$ARM" 'swift run lasttrack shutdown arm --action sleep'
expect_ask "$ARM" 'swift run -c release lasttrack shutdown arm'
expect_ask "$ARM" 'LastTrack shutdown arm'
expect_ask "$ARM" "'lasttrack' shutdown 'arm'"
expect_ask "$ARM" 'l\asttrack shutdown ar\m'
expect_ask "$ARM" "nohup sh -c 'lasttrack wait && lasttrack shutdown arm --action shutdown' >/dev/null 2>&1 &"
expect_ask "$ARM" 'bash -lc "lasttrack shutdown arm"'
expect_ask "$ARM" 'zsh -c "cd /tmp; lasttrack shutdown arm"'
expect_ask "$ARM" 'bash -o pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'bash -eo pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'bash -euo pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'bash -e -u -o pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'bash -ceo pipefail "lasttrack shutdown arm"'
expect_ask "$ARM" 'zsh -O extglob -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'sh -eo pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" "sh -c \"sh -c 'lasttrack shutdown arm'\""
expect_ask "$ARM" 'FOO=1 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=0 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 LASTTRACK_DRY_RUN=0 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env LASTTRACK_DRY_RUN=0 lasttrack shutdown arm'
expect_ask "$ARM" 'env LASTTRACK_DRY_RUN=1 LASTTRACK_DRY_RUN=0 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env -u LASTTRACK_DRY_RUN lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env --unset LASTTRACK_DRY_RUN lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env --unset=LASTTRACK_DRY_RUN lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env -uLASTTRACK_DRY_RUN lasttrack shutdown arm'
expect_ask "$ARM" 'env LASTTRACK_DRY_RUN=1 -u LASTTRACK_DRY_RUN lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env -i lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env - lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env --ignore-environment lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 env -iu FOO lasttrack shutdown arm'
expect_ask "$ARM" 'env LASTTRACK_DRY_RUN=1 -i PATH=/usr/local/bin lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 sudo lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 sudo -u me lasttrack shutdown arm'
expect_ask "$ARM" 'env LASTTRACK_DRY_RUN=1 sudo lasttrack shutdown arm'
expect_ask "$ARM" 'sudo LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 doas lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 doas -u me lasttrack shutdown arm'
expect_ask "$ARM" 'doas LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=1 exec -c lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN=true lasttrack shutdown arm'
expect_ask "$ARM" 'LASTTRACK_DRY_RUN= lasttrack shutdown arm'
expect_ask "$CONFIG" 'LASTTRACK_DRY_RUN=1 sudo env -u LASTTRACK_DRY_RUN lasttrack config set endAction sleep'
expect_ask "$ARM" 'env FOO=1 lasttrack shutdown arm'
expect_ask "$ARM" "env -S 'lasttrack shutdown arm'"
expect_ask "$ARM" 'sudo -u me lasttrack shutdown arm'
expect_ask "$ARM" 'command lasttrack shutdown arm'
expect_ask "$ARM" 'exec lasttrack shutdown arm'
expect_ask "$ARM" 'nice -n 5 lasttrack shutdown arm'
expect_ask "$ARM" 'timeout 10 lasttrack shutdown arm'
expect_ask "$ARM" 'caffeinate -i lasttrack shutdown arm'
expect_ask "$ARM" 'time lasttrack shutdown arm'
expect_ask "$ARM" 'time -p lasttrack shutdown arm'
expect_ask "$ARM" '/usr/bin/time -p lasttrack shutdown arm'
expect_ask "$ARM" '/usr/bin/time -l -o /tmp/t.txt lasttrack shutdown arm'
expect_ask "$ARM" 'gtime -f %e lasttrack shutdown arm'
expect_ask "$ARM" 'time -p bash -eo pipefail -c "lasttrack shutdown arm"'
expect_ask "$ARM" 'stdbuf -oL lasttrack shutdown arm'
expect_ask "$ARM" 'stdbuf -o 0 -e 0 lasttrack shutdown arm'
expect_ask "$ARM" 'script -q /dev/null lasttrack shutdown arm'
expect_ask "$ARM" 'script -q /tmp/typescript lasttrack shutdown arm --action sleep'
expect_ask "$ARM" 'script -qc "lasttrack shutdown arm" /dev/null'
expect_ask "$ARM" 'unbuffer lasttrack shutdown arm'
expect_ask "$ARM" 'unbuffer -p lasttrack shutdown arm'
expect_ask "$ARM" 'find . -maxdepth 0 -exec lasttrack shutdown arm \;'
expect_ask "$ARM" 'find . -maxdepth 0 -execdir /usr/local/bin/lasttrack shutdown arm {} +'
expect_ask "$ARM" "find . -name x -ok sh -c 'lasttrack shutdown arm' ';'"
expect_ask "$ARM" 'find . -name a -exec echo {} \; -exec lasttrack shutdown arm \;'
expect_ask "$ARM" 'watch -n 5 lasttrack shutdown arm'
expect_ask "$CONFIG" 'time -p lasttrack config set endAction sleep'
expect_ask "$CONFIG" 'find . -maxdepth 0 -exec lasttrack config set endAction shutdown \;'
expect_ask "$ARM" 'cd /tmp && lasttrack status && lasttrack shutdown arm --action shutdown'
expect_ask "$ARM" 'lasttrack status; lasttrack shutdown arm'
expect_ask "$ARM" 'lasttrack wait || lasttrack shutdown arm'
expect_ask "$ARM" 'lasttrack shutdown arm 2>&1 | tee arm.log'
expect_ask "$ARM" 'lasttrack shutdown arm>/dev/null'
expect_ask "$ARM" $'lasttrack status\nlasttrack shutdown arm'
expect_ask "$ARM" $'lasttrack status \\\n  && lasttrack shutdown arm'
expect_ask "$ARM" '( lasttrack shutdown arm )'
expect_ask "$ARM" '{ lasttrack shutdown arm; }'
expect_ask "$ARM" 'if lasttrack wait; then lasttrack shutdown arm; fi'
expect_ask "$ARM" 'while true; do lasttrack shutdown arm; break; done'
expect_ask "$ARM" 'echo $(lasttrack shutdown arm)'
expect_ask "$ARM" 'echo "armed: $(lasttrack shutdown arm --json)"'
expect_ask "$ARM" 'echo `lasttrack shutdown arm`'
expect_ask "$ARM" 'diff <(lasttrack shutdown arm) /dev/null'
expect_ask "$ARM" 'eval "lasttrack shutdown arm"'
expect_ask "$ARM" "eval lasttrack shutdown \$'arm'"
expect_ask "$ARM" 'lasttrack shutdown "$WHAT"'
expect_ask "$ARM" 'LT=lasttrack; $LT shutdown arm'
expect_ask "$ARM" 'echo arm | xargs lasttrack shutdown'
expect_ask "$ARM" 'echo shutdown arm | xargs lasttrack'
expect_ask "$ARM" $'cat <<EOF | sh\nlasttrack shutdown arm\nEOF'
# The text of a here-document is not code: a lone quote or bracket in it hides nothing after it.
expect_ask "$ARM" $'cat > notes.md <<\'EOF\'\nDon\'t forget\nEOF\nlasttrack shutdown arm --action shutdown'
expect_ask "$ARM" $'git commit -m "$(cat <<\'EOF\'\nIt doesn\'t arm (yet\nEOF\n)" && lasttrack shutdown arm'
expect_ask "$ARM" $'git commit -m "$(cat <<\'EOF\'\nIt doesn\'t arm\nEOF)" && lasttrack shutdown arm'
expect_ask "$ARM" $'cat <<-EOF > a; cat <<"B C" > b\n\tisn\'t\n\tEOF\nwon\'t\nB C\nlasttrack shutdown arm'
expect_ask "$ARM" $'echo $((1<<2))\nlasttrack shutdown arm'
expect_ask "$ARM" $'bash <<\'EOF\'\necho "it\'s time"\nlasttrack shutdown arm\nEOF'
expect_ask "$ARM" 'args=(shutdown arm --action shutdown); lasttrack "${args[@]}"'
expect_ask "$ARM" 'lasttrack $(echo shutdown arm)'
expect_ask "$ARM" 'LT="lasttrack shutdown arm"; $LT'
expect_ask "$ARM" 'LT="lasttrack shutdown arm"; $LT --action shutdown'
expect_ask "$ARM" 'LT="lasttrack shutdown"; $LT arm'
expect_ask "$ARM" 'LT="lasttrack shutdown arm"; eval "$LT --action shutdown"'
expect_ask "$ARM" 'LT="lasttrack shutdown --action sleep arm"; $LT'
expect_ask "$ARM" 'export LT="lasttrack shutdown arm" X=--dry-run; $LT'
expect_ask "$ARM" 'LT="lasttrack shutdown arm"; LASTTRACK_DRY_RUN=1 sudo $LT'
expect_none 'LT="lasttrack shutdown arm"; LASTTRACK_DRY_RUN=1 $LT'
expect_none 'LT="lasttrack shutdown arm --dry-run"; $LT'
expect_none 'LT="lasttrack shutdown arm"; $LT --dry-run'
expect_none 'cd ~/Code/LastTrack && "$EDITOR" "$file"'
expect_none 'lasttrack status; $PYTHON "$script"'
# A variable is read as the value that the command gives it: program and arguments may each be in their own.
expect_ask "$ARM" 'LT=lasttrack; A="shutdown arm"; $LT $A'
expect_ask "$ARM" 'LT=lasttrack; A="shutdown arm"; $LT "$A" --action sleep'
expect_ask "$ARM" 'B="$(command -v lasttrack)"; A="shutdown arm"; $B $A'
expect_ask "$ARM" 'A=arm; LT="lasttrack shutdown"; $LT $A'
expect_ask "$ARM" $'bin=.build/debug/lasttrack\nargs=(shutdown arm)\n"$bin" "${args[@]}"'
expect_ask "$ARM" $'bin=.build/debug/lasttrack\nargs=(config set endAction sleep)\n"$bin" "${args[@]}"'
expect_ask "$ARM" $'LT=(lasttrack\n shutdown\n arm\n)\n"${LT[@]}"'
expect_ask "$ARM" $'LT="lasttrack shutdown \\\n arm"; $LT'
expect_ask "$ARM" 'LT=(lasttrack shutdown); LT+=(arm); "${LT[@]}"'
expect_ask "$ARM" 'LT="lasttrack shutdown"; LT="$LT arm"; $LT'
expect_ask "$ARM" 'ROOT=.build/debug; LT="$ROOT/lasttrack shutdown"; $LT arm'
expect_ask "$ARM" 'f() { $LT; }; LT="lasttrack shutdown arm"; f'
expect_ask "$ARM" 'f() { "$@" --json; }; f lasttrack shutdown arm'
expect_ask "$ARM" 'for c in "lasttrack shutdown arm"; do $c; done'
expect_ask "$ARM" 'CMD="lasttrack shutdown arm; echo hi"; eval "$CMD"'
expect_ask "$ARM" 'A="shutdown arm"; lasttrack $A --json extra'
expect_ask "$ARM" 'LT=status; for LT in "lasttrack shutdown arm"; do $LT; done'
expect_ask "$ARM" 'LT=(lasttrack shutdown arm); sudo "${LT[@]}"'
expect_ask "$ARM" 'LT=(echo $(lasttrack shutdown arm)); "${LT[@]}"'
expect_ask "$CONFIG" 'LT="lasttrack config set"; $LT endAction shutdown'
expect_ask "$CONFIG" 'LT="lasttrack config"; $LT set endAction shutdown'
expect_none 'LT=(lasttrack shutdown arm); "${LT[@]}" --dry-run'
expect_none "LT=(lasttrack shutdown arm --action 'sleep' --dry-run); \"\${LT[@]}\""
expect_none 'LT=(lasttrack shutdown arm --dry-run); "${LT[@]}"'
# The arming words in a text, or in a dry run, say nothing of the other commands.
expect_none 'git commit -m "guard asks for lasttrack shutdown arm"; $EDITOR notes.md'
expect_none 'grep -rn "lasttrack shutdown arm" docs | $PAGER -R'
expect_none 'LT=lasttrack; $LT status; echo "to arm: lasttrack shutdown arm"'
expect_none 'LASTTRACK_DRY_RUN=1 lasttrack shutdown arm > out.json; "$JQ" . out.json'
expect_none 'lasttrack shutdown arm --help; $EDITOR x'
expect_none 'cd ~/Code/LastTrack && make ARCH=arm64; $CC arm'
expect_none 'cd ~/Code/LastTrack && "$BIN" --arch arm'
expect_none 'F=~/Code/LastTrack/Sources/EndAction.swift; $EDITOR "$F"'
expect_none 'cd ~/Code/LastTrack && CC=clang; $CC -arch arm "$file"'
# The shell runs the $(...) of a here-document whose word is not quoted, whatever quotes stand around it.
expect_ask "$ARM" $'cat <<EOF\nWe don\'t wait: $(lasttrack shutdown arm)\nEOF'
expect_ask "$ARM" $'cat <<EOF\nWe don\'t wait: `lasttrack shutdown arm`\nEOF'
expect_ask "$ARM" $'echo "$(cat <<EOF\nWe don\'t wait: $(lasttrack shutdown arm)\nEOF\n)"'
expect_none $'cat <<EOF\nWe don\'t wait: \\$(lasttrack shutdown arm)\nEOF'
expect_none $'cat <<\'EOF\'\nWe don\'t wait: $(lasttrack shutdown arm)\nEOF'
expect_ask "$ARM" 'echo arm | xargs -I{} lasttrack shutdown {}'
expect_ask "$ARM" 'echo arm | xargs -I % lasttrack shutdown %'

# --- changing the end action -------------------------------------------------------------------
expect_ask "$CONFIG" 'lasttrack config set endAction sleep'
expect_ask "$CONFIG" 'echo endAction | xargs -I{} lasttrack config set {} sleep'
expect_ask "$CONFIG" 'lasttrack config set endaction shutdown --json'
expect_ask "$CONFIG" 'lasttrack config set ENDACTION shutdown'
expect_ask "$CONFIG" 'lasttrack config set "$KEY" sleep'
expect_ask "$CONFIG" 'echo endAction sleep | xargs lasttrack config set'

# --- a shell that reads its commands from stdin, when the command mentions lasttrack ------------
expect_ask "$STDIN" "echo 'lasttrack shutdown arm' | sh"
expect_ask "$STDIN" "bash <<< 'lasttrack shutdown arm'"
expect_ask "$STDIN" 'printf "%s\n" "lasttrack shutdown arm" | bash -s'

# --- no decision -------------------------------------------------------------------------------
expect_none 'lasttrack status --json'
expect_none 'lasttrack status'
expect_none 'lasttrack agents --json'
expect_none 'lasttrack doctor --json'
expect_none 'lasttrack --version'
expect_none 'lasttrack shutdown disarm'
expect_none 'lasttrack shutdown cancel --json'
expect_none 'lasttrack --dry-run shutdown arm'
expect_none 'lasttrack shutdown arm --action sleep --dry-run'
expect_none 'LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'env LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=0 LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'env LASTTRACK_DRY_RUN=0 LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'env -u LASTTRACK_DRY_RUN LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'env -i LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'env -i PATH=/usr/bin LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=1 env -u FOO lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=1 env FOO=1 lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=1 nice -n 5 lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=1 time -p lasttrack shutdown arm'
expect_none 'LASTTRACK_DRY_RUN=1 timeout 10 lasttrack shutdown arm'
expect_none 'sudo env LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'sudo -u me env LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'doas env LASTTRACK_DRY_RUN=1 lasttrack shutdown arm'
expect_none 'sudo lasttrack shutdown arm --dry-run'
expect_none 'LASTTRACK_DRY_RUN=1 env -u LASTTRACK_DRY_RUN lasttrack shutdown arm --dry-run'
expect_none 'LASTTRACK_DRY_RUN=1 sudo lasttrack status'
expect_none 'lasttrack shutdown arm --help'
expect_none 'lasttrack config list'
expect_none 'lasttrack config get endAction'
expect_none 'lasttrack config set grace 60'
expect_none 'lasttrack config set batteryFloor 20'
expect_none 'lasttrack hold for 2h'
expect_none 'lasttrack awake on'
expect_none 'lasttrack awake idle off'
expect_none 'lasttrack wait --timeout 600 && say done'
expect_none "nohup sh -c 'lasttrack wait && say done' >/dev/null 2>&1 &"
expect_none 'grep -rn "lasttrack shutdown arm" skill/'
expect_none "grep -rn 'lasttrack shutdown arm' skill/ | head"
expect_none 'git commit -m "Ask before lasttrack shutdown arm"'
expect_none "git log --oneline --grep 'lasttrack shutdown arm'"
expect_none "echo 'run: lasttrack shutdown arm'"
expect_none 'echo arm; lasttrack status'
expect_none 'rg "config set endAction" Sources'
expect_none 'cd ~/Code/LastTrack && swift test --no-parallel --filter LastTrackControlTests'
expect_none 'bash scripts/test-guard-arm.sh # lasttrack shutdown arm'
expect_none 'ls ~/Code/LastTrack'
expect_none $'cat > notes.md <<\'EOF\'\nThe guard asks before lasttrack arms the end action.\nEOF'
expect_none $'cat > notes.md <<\'EOF\'\nDon\'t worry (lasttrack shows it\nEOF\nlasttrack status'
expect_none 'echo 5 | xargs -I{} lasttrack agents --json'
expect_none 'lasttrack status; $EDITOR'
expect_none 'swift run lasttrack status --json'
expect_none 'bash -euo pipefail -c "lasttrack status"'
expect_none 'time -p lasttrack status'
expect_none '/usr/bin/time -p lasttrack wait --timeout 60'
expect_none 'stdbuf -oL lasttrack agents --json'
expect_none 'script -q /dev/null lasttrack status'
expect_none 'unbuffer lasttrack status'
expect_none 'find . -maxdepth 0 -exec lasttrack status \;'
expect_none 'find . -name "*.md" -exec grep -l "lasttrack shutdown arm" {} +'
expect_none 'time -p lasttrack shutdown arm --dry-run'
expect_none 'watch -n 5 lasttrack status'
expect_none 'rm -rf build'
expect_none ''

# --- input the guard cannot read ---------------------------------------------------------------
got="$(decision '{"tool_input":{"command":"lasttrack shutdown arm"')"
if [[ "$got" == "ask: lasttrack: the guard could not read"* ]]; then ok; else bad "unreadable input that mentions lasttrack -> $got"; fi
got="$(decision '{"tool_input":')"
if [[ "$got" == none ]]; then ok; else bad "unreadable input without lasttrack -> $got"; fi

# --- a long command stays fast (the hook runs before every Bash call) ---------------------------
long="cat > /tmp/notes.md <<'EOF'"$'\n'
for _ in $(seq 1 400); do long+="LastTrack keeps the Mac awake while the agents work; lasttrack status shows them."$'\n'; done
long+="EOF"
start=$(date +%s)
got="$(decision "$(hook_input "$long")")"
elapsed=$(( $(date +%s) - start ))
if [[ "$got" == none && $elapsed -le 5 ]]; then ok; else bad "long command (${#long} chars): $got in ${elapsed}s"; fi

# --- the script stays pure ---------------------------------------------------------------------
if grep -nE '(^|[^-])\b(curl|ssh|nc|osascript|open)\b ' "$GUARD" | grep -v '^[0-9]*:#' >/dev/null; then
    bad "guard-arm.sh calls a network or app tool"
else ok; fi
if grep -nE '^[^#]*\blasttrack (status|shutdown|config|awake|hold)' "$GUARD" | grep -v 'REASON_' >/dev/null; then
    bad "guard-arm.sh runs lasttrack"
else ok; fi

# --- wiring ------------------------------------------------------------------------------------
if [[ -f "$HOOKS" ]] && jq -e '
    .hooks.PreToolUse | length == 1 and (.[0].matcher == "Bash") and
    (.[0].hooks[0].type == "command") and
    (.[0].hooks[0].command == "${CLAUDE_PLUGIN_ROOT}/skill/lasttrack/scripts/guard-arm.sh") and
    (.[0].hooks[0].args == [])' "$HOOKS" >/dev/null; then ok; else bad "hooks/hooks.json does not run the guard on Bash in exec form"; fi
frontmatter="$(awk 'NR==1{next} $0=="---"{exit} {print}' "$SKILL")"
if grep -q '^hooks:' <<<"$frontmatter" && grep -q '^  PreToolUse:' <<<"$frontmatter" \
    && grep -q 'matcher: "Bash"' <<<"$frontmatter" && grep -q 'scripts/guard-arm.sh' <<<"$frontmatter"; then
    ok
else
    bad "SKILL.md frontmatter has no PreToolUse hook running scripts/guard-arm.sh"
fi

# The frontmatter hook runs the guard from the skill folder. Claude Code 2.1.351 gives a linked
# skill's frontmatter hook CLAUDE_PLUGIN_ROOT = the skill folder, and a plugin skill's the plugin
# root, where hooks/hooks.json already runs the guard: there the frontmatter hook must do nothing,
# so that one command never meets the guard twice.
fm_command="$(sed -n "s/^ *command: '\\(.*\\)'$/\\1/p" <<<"$frontmatter")"
arm_input="$(hook_input 'lasttrack shutdown arm')"
got="$(printf '%s' "$arm_input" | CLAUDE_PLUGIN_ROOT="$ROOT/skill/lasttrack" /bin/sh -c "$fm_command")"
if [[ "$got" == *'"permissionDecision":"ask"'* ]]; then ok; else bad "frontmatter hook in a linked skill does not run the guard: $got"; fi
got="$(printf '%s' "$arm_input" | CLAUDE_PLUGIN_ROOT="$ROOT" /bin/sh -c "$fm_command")"
if [[ -z "$got" && ! -e "$ROOT/scripts/guard-arm.sh" ]]; then ok; else bad "frontmatter hook in a plugin install runs a second guard: $got"; fi
got="$(printf '%s' "$arm_input" | env -u CLAUDE_PLUGIN_ROOT HOME="$WORK" /bin/sh -c "$fm_command")"
if [[ -z "$got" ]]; then ok; else bad "frontmatter hook without a plugin root or a linked skill: $got"; fi

if [[ $failures -gt 0 ]]; then echo "test-guard-arm: $failures of $count failed"; exit 1; fi
echo "test-guard-arm: ok ($count cases)"
