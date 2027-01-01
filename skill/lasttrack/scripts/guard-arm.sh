#!/bin/bash
# Claude Code PreToolUse hook (matcher Bash): asks the user to confirm before a command arms Last
# Track's end action or changes it. Arming makes the Mac shut down or sleep once the last agent
# ends, so an agent must never do it on its own initiative; this turns the skill's first rule into
# a prompt the user answers.
#
# Input: the hook JSON on stdin; the command is tool_input.command, read with plutil (built into
# macOS), or jq when plutil cannot read it. Output: nothing (no decision, the usual permission
# rules apply) or a PreToolUse "ask" decision with its reason. It always exits 0. It reads no
# file, runs no lasttrack command and makes no network call.
#
# The CLI forms that arm or change the end action (Sources/LastTrackControl/CLIParser.swift):
#   lasttrack shutdown arm [--grace <s>] [--action shutdown|sleep] [--json]   flags in any order
#   lasttrack config set endAction <value>                                    key in any case
# `--dry-run` anywhere, or LASTTRACK_DRY_RUN=1 in the environment of that command, talks to a
# dry-run instance only: no decision. The last assignment of LASTTRACK_DRY_RUN before the command
# wins (`LASTTRACK_DRY_RUN=1 LASTTRACK_DRY_RUN=0 lasttrack ...` is not dry), and `env -u
# LASTTRACK_DRY_RUN`, `env -i`, `env -`, `exec -c`, `sudo` and `doas` reset it (a value given after
# them, through `env`, counts again; one given to sudo or doas itself does not). `--help` or `-h` only prints the help: no decision. Every other lasttrack
# command (status, agents, wait, doctor, config list|get, config set of another key, awake, hold,
# shutdown disarm|cancel) gets no decision. `config set grace` changes the delay, not the action,
# and is left to the skill's rule 2.
#
# How a command is read: it is split into segments on && || ; | & ( ) and newlines, quotes and
# backslashes are removed as the shell would, and redirections are dropped. In each segment the
# command word is found after VAR=value prefixes, shell keywords and the wrappers env, command,
# builtin, exec, nohup, time (also /usr/bin/time and gtime, with -p -l -o file and the like), nice,
# sudo, doas, caffeinate, timeout, xargs, arch, stdbuf, unbuffer, script (`script -q /dev/null cmd`
# and `script -c 'cmd'`), watch, `find -exec|-execdir|-ok|-okdir ... ;|+` and
# `swift run lasttrack`; a lasttrack called by any path (/usr/local/bin/lasttrack,
# .build/debug/lasttrack, ...) and in any case counts. The guard also reads, as commands of their
# own: the string after `sh|bash|zsh|dash|ksh|fish -c` (also `-lc`, and `-eo pipefail -c`,
# `-euo pipefail -c` and `-O extglob -c`, where a grouped flag with o or O takes the next word), the words after
# eval, the argument of `env -S`, and $(...), `...`, <(...) and >(...).
# Text that only mentions a command (an argument of grep, echo, git commit -m) is not a command.
# A command word that is a variable is read as the value that the same command gives it: a string, an
# array, or what `+=` adds. Unresolved values are treated as possibly arming: a subcommand that is a
# variable; a command word that is an unknown one, when what follows has the arming shape, or may have it
# and the command says `arm` or `endAction`; `xargs lasttrack shutdown|config` whose words come from stdin.
#
# Limits, said in the README too: a script written to a file and then run is not read; another
# interpreter (python -c, perl -e, ruby -e, node -e, osascript's `do shell script`, php -r) is not
# read; a shell function or an alias defined in the same command (`f(){ lasttrack "$@"; }; f
# shutdown arm`) is not followed; a command that never spells the name lasttrack (`l=last;
# ${l}track shutdown arm`, a symlink or copy of the CLI under another name) is not read at all; a
# wrapper not listed above is not looked through; a shell
# that reads its commands from a pipe, a here-string or stdin gets an ask only when the command
# mentions lasttrack; here-document bodies are read as commands, each on its own (so an ask on a body
# that is only text is possible); a request written straight to the app's control socket is not read. Only
# Claude Code runs this hook.

REASON_ARM="lasttrack: arming makes the Mac shut down or sleep when the last agent ends; confirm the user asked for it"
REASON_CONFIG="lasttrack: this changes the end action, whether the Mac shuts down or sleeps when the last agent ends; confirm the user asked for it"
REASON_STDIN="lasttrack: a shell reads its commands from stdin here and the command mentions lasttrack, so the guard cannot see whether it arms the end action; confirm the user asked for it"
REASON_UNREAD="lasttrack: the guard could not read this command and it mentions lasttrack; confirm the user asked for it"

export LC_ALL=C
MAX_DEPTH=8
REASON=""
STDIN_SHELL=0
SAYS_ARM=0
SAYS_WORD=0
VAR_NAMES=()
VAR_VALUES=()
RESOLVING=0
US=$'\037'
NL_CODE=$'\036'

ask() {
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$1"
    exit 0
}

flag() { [ -z "$REASON" ] && REASON="$1"; return 0; }

LT='[Ll][Aa][Ss][Tt][Tt][Rr][Aa][Cc][Kk]'
END_ACTION='[Ee][Nn][Dd][Aa][Cc][Tt][Ii][Oo][Nn]'

# --- the arguments of one lasttrack call -------------------------------------------------------
# $1 = dry run set in the environment, $2 = words may come from xargs, $3 = the command word is a
# variable, so this may not be lasttrack at all; then the arguments.
check_lasttrack() {
    local dry_env="$1" via_xargs="$2" unsure="$3"; shift 3
    local a name="" p0="" p1="" count=0 skip=0 arm=0
    [ "$dry_env" = 1 ] && return 0
    for a in "$@"; do
        case "$a" in --dry-run|--help|-h) return 0 ;; esac
    done
    for a in "$@"; do
        if [ $skip -eq 1 ]; then skip=0; continue; fi
        case "$a" in
            --grace|--action|--timeout) skip=1; continue ;;
            --*) continue ;;
        esac
        if [ -z "$name" ]; then name="$a"; continue; fi
        count=$((count + 1))
        [ $count -eq 1 ] && p0="$a"
        [ $count -eq 2 ] && p1="$a"
        case "$a" in arm|*'$'*) arm=1 ;; esac
        # With an unresolved command name, any arming-shaped word counts.
        case "$name" in *'$'*) case "$a" in $END_ACTION) arm=1 ;; esac ;; esac
    done
    case "$name" in
        shutdown)
            [ $arm -eq 1 ] && flag "$REASON_ARM"
            [ "$via_xargs" = 1 ] && [ $count -eq 0 ] && flag "$REASON_ARM"
            ;;
        config)
            case "$p0" in
                set|*'$'*)
                    case "$p1" in $END_ACTION|*'$'*) flag "$REASON_CONFIG" ;; esac
                    [ "$via_xargs" = 1 ] && [ $count -lt 2 ] && flag "$REASON_CONFIG"
                    ;;
                "") [ "$via_xargs" = 1 ] && flag "$REASON_CONFIG" ;;
            esac
            ;;
        # A subcommand in a variable may hold its arguments too: "${args[@]}". After a command word that is
        # an unknown variable itself, only if the arming word is somewhere: `$EDITOR "$file"` is an
        # everyday command.
        *'$'*) { [ $arm -eq 1 ] || { [ $count -eq 0 ] && { [ "$unsure" = 0 ] || [ "$SAYS_WORD" = 1 ]; }; }; } && flag "$REASON_ARM" ;;
        "") [ "$via_xargs" = 1 ] && flag "$REASON_ARM" ;;
    esac
    return 0
}

# remember <word>: keeps the value of a VAR=value or VAR+=value word. VAR="$VAR more" holds the last one.
remember() {
    local name="${1%%=*}" value="${1#*=}" k more=0 plain braced
    case "$name" in *+) more=1; name="${name%+}" ;; esac
    case "$name" in ""|[0-9]*|*[!A-Za-z0-9_]*) return 0 ;; esac
    plain="\$$name"; braced="\${$name}"
    for ((k = ${#VAR_NAMES[@]} - 1; k >= 0; k--)); do
        [ "${VAR_NAMES[k]}" = "$name" ] || continue
        [ $more -eq 1 ] && { VAR_VALUES[k]="${VAR_VALUES[k]}$value"; return 0; }
        value="${value//"$braced"/${VAR_VALUES[k]}}"; value="${value//"$plain"/${VAR_VALUES[k]}}"
        break
    done
    VAR_NAMES+=("$name"); VAR_VALUES+=("$value")
}

# variable_name <word>: sets NAME when the whole word is one variable, $VAR, ${VAR} or ${VAR[@]}.
variable_name() {
    NAME=""
    case "$1" in '$'*) ;; *) return 0 ;; esac
    NAME="${1#\$}"
    case "$NAME" in "{"*"}") NAME="${NAME#\{}"; NAME="${NAME%\}}"; NAME="${NAME%\[[@*0-9]\]}" ;; esac
    case "$NAME" in *[!A-Za-z0-9_]*) NAME="" ;; esac
}

# check_call <dry run> <xargs> <unsure> <arguments>: one call of lasttrack, as written, then with the last value
# of the variables in it: what stands after `"${args[@]}"` changes nothing to what it holds.
check_call() {
    local word k found=0
    local -a args=() more
    check_lasttrack "$@"
    for word in "${@:4}"; do
        variable_name "$word"
        for ((k = ${#VAR_NAMES[@]} - 1; k >= 0; k--)); do
            [ -n "$NAME" ] && [ "${VAR_NAMES[k]}" = "$NAME" ] && break
        done
        if [ $k -lt 0 ]; then args+=("$word"); continue; fi
        found=1
        read -r -d '' -a more <<<"${VAR_VALUES[k]}"
        args+=(${more[@]+"${more[@]}"})
    done
    [ $found -eq 1 ] && check_lasttrack "$1" "$2" "$3" ${args[@]+"${args[@]}"}
    return 0
}

# check_variable <depth> <dry run> <command word> <arguments>: a command whose first word is a variable.
# Every value that the command gives it is read with the arguments after it, as eval would.
check_variable() {
    local depth="$1" dry_env="$2" word="$3"; shift 3
    local name k known=0 rest=""
    local -a first
    variable_name "$word"; name="$NAME"
    case "$name" in
        "") ;;
        *)
            [ $# -gt 0 ] && rest="$(printf ' %q' "$@")"
            [ "$dry_env" = 1 ] && dry_env="LASTTRACK_DRY_RUN=1 "
            for ((k = 0; k < ${#VAR_NAMES[@]}; k++)); do
                [ "${VAR_NAMES[k]}" = "$name" ] || continue
                case "${VAR_VALUES[k]}" in
                    # What a command printed, or a value that holds itself: not known.
                    '$'|*'$'"$name"|*'$'"$name"[!A-Za-z0-9_]*|*'${'"$name"[!A-Za-z0-9_]*) continue ;;
                esac
                known=1
                case "${VAR_VALUES[k]}" in *$LT*|*'$'*) ;; *) continue ;; esac
                [ "$RESOLVING" -lt 4 ] || { known=0; break; }
                RESOLVING=$((RESOLVING + 1))
                scan "${dry_env#0}${VAR_VALUES[k]}$rest" $((depth + 1))
                # An array without its [@] gives its first word only.
                case "${word##*\]\}}:${VAR_VALUES[k]}" in
                    ?*': '*) read -r -a first <<<"${VAR_VALUES[k]}"; scan "${dry_env#0}${first[0]:-}$rest" $((depth + 1)) ;;
                esac
                RESOLVING=$((RESOLVING - 1))
            done
            case "$dry_env" in LASTTRACK*) dry_env=1 ;; esac ;;
    esac
    [ $known -eq 1 ] && return 0
    # Unknown: the variable may hold the arming words, if the command says them. The arguments of a
    # function are often a whole command.
    if [ "$SAYS_ARM" = 1 ]; then
        case "$word" in
            '$@'|'$*'|'$'[0-9]|'${@'*|'${*'*|'${'[0-9]*) check_lasttrack "$dry_env" 0 1 shutdown arm "$@" ;;
            *) [ $# -eq 0 ] && [ "$dry_env" = 0 ] && flag "$REASON_ARM" ;;
        esac
    fi
    check_call "$dry_env" 0 1 "$@"
}

# skip_assignments <words>: sets SKIPPED to the number of leading VAR=value words.
skip_assignments() {
    SKIPPED=0
    while [ $# -gt 0 ]; do
        case "$1" in
            [A-Za-z_]*=*) case "${1%%=*}" in *[!A-Za-z0-9_]*) return 0 ;; esac ;;
            *) return 0 ;;
        esac
        SKIPPED=$((SKIPPED + 1)); shift
    done
}

# --- one segment: the words of a simple command, quotes already removed ----------------------
# $1 = depth, then the words.
check_segment() {
    local depth="$1"; shift
    local dry_env=0 via_xargs=0 word base
    # Prefixes and wrappers before the command word.
    while [ $# -gt 0 ]; do
        word="$1"
        case "$word" in
            LASTTRACK_DRY_RUN=1) dry_env=1; shift; continue ;;
            LASTTRACK_DRY_RUN=*) dry_env=0; shift; continue ;;
            [A-Za-z_]*=*)
                case "${word%%=*}" in *[!A-Za-z0-9_]*) ;; *) shift; continue ;; esac ;;
            '!'|'{'|'}'|if|then|elif|else|fi|do|done|while|until) shift; continue ;;
        esac
        base="${word##*/}"
        case "$base" in
            env)
                shift
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -S|--split-string) [ $# -ge 2 ] && scan "$2" $((depth + 1)); return 0 ;;
                        -S*) scan "${1#-S}" $((depth + 1)); return 0 ;;
                        -u|--unset) shift; [ "${1:-}" = LASTTRACK_DRY_RUN ] && dry_env=0; [ $# -gt 0 ] && shift ;;
                        -u?*|--unset=*) [ "${1#-u}" = LASTTRACK_DRY_RUN ] || [ "${1#--unset=}" = LASTTRACK_DRY_RUN ] && dry_env=0; shift ;;
                        -P|-C|--chdir) shift; [ $# -gt 0 ] && shift ;;
                        -|-i|--ignore-environment) dry_env=0; shift ;;
                        -[!-]*u) case "$1" in *i*) dry_env=0 ;; esac; shift; [ "${1:-}" = LASTTRACK_DRY_RUN ] && dry_env=0; [ $# -gt 0 ] && shift ;;
                        -[!-]*i*) dry_env=0; shift ;;
                        LASTTRACK_DRY_RUN=1) dry_env=1; shift ;;
                        LASTTRACK_DRY_RUN=*) dry_env=0; shift ;;
                        -*|[A-Za-z_]*=*) shift ;;
                        *) break ;;
                    esac
                done ;;
            command|builtin|nohup|arch)
                shift
                while [ $# -gt 0 ]; do case "$1" in -*) shift ;; *) break ;; esac; done ;;
            doas)
                # doas runs the command with a fresh environment: LASTTRACK_DRY_RUN does not cross it
                dry_env=0
                shift
                while [ $# -gt 0 ]; do case "$1" in -u|-C) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done
                skip_assignments "$@"; shift "$SKIPPED" ;;
            exec)
                shift
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -a) shift; [ $# -gt 0 ] && shift ;;
                        -*c*) dry_env=0; shift ;;
                        -*) shift ;;
                        *) break ;;
                    esac
                done ;;
            nice)
                shift
                while [ $# -gt 0 ]; do case "$1" in -n) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done ;;
            sudo)
                # sudo resets the environment (and may refuse VAR=value words): LASTTRACK_DRY_RUN
                # set before it, or on it, does not count; `sudo env LASTTRACK_DRY_RUN=1 ...` does.
                dry_env=0
                shift
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -u|-g|-C|-D|-h|-p|-r|-t|-U|-T|-R) shift; [ $# -gt 0 ] && shift ;;
                        --) shift; break ;;
                        -*) shift ;;
                        *) break ;;
                    esac
                done
                skip_assignments "$@"; shift "$SKIPPED" ;;
            caffeinate)
                shift
                while [ $# -gt 0 ]; do case "$1" in -t|-w) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done ;;
            timeout|gtimeout)
                shift
                while [ $# -gt 0 ]; do case "$1" in -s|-k|--signal|--kill-after) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done
                [ $# -gt 0 ] && shift ;;
            time|gtime)
                shift
                while [ $# -gt 0 ]; do case "$1" in -o|-f|--output|--format) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done ;;
            stdbuf)
                shift
                while [ $# -gt 0 ]; do case "$1" in -i|-o|-e) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done ;;
            unbuffer)
                shift
                while [ $# -gt 0 ]; do case "$1" in -*) shift ;; *) break ;; esac; done ;;
            script)
                # macOS: script [-aeFkqr] [-t time] [file [command ...]]; Linux: script -c <string> [file]
                shift
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -c|--command) [ $# -ge 2 ] && scan "$2" $((depth + 1)); return 0 ;;
                        --command=*) scan "${1#--command=}" $((depth + 1)); return 0 ;;
                        -t|-T|-I|-O|-B|-E|-m|--timing|--log-in|--log-out|--log-io) shift; [ $# -gt 0 ] && shift ;;
                        -*c*) [ $# -ge 2 ] && scan "$2" $((depth + 1)); return 0 ;;
                        -*) shift ;;
                        *) break ;;
                    esac
                done
                [ $# -gt 0 ] && shift ;;
            watch)
                # watch joins its words and runs them through sh -c
                shift
                while [ $# -gt 0 ]; do case "$1" in -n|-i|--interval) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac; done
                scan "$*" $((depth + 1)); return 0 ;;
            xargs)
                via_xargs=1
                shift
                local mark="" sign=\$ xword
                local -a xwords=()
                while [ $# -gt 0 ]; do
                    case "$1" in
                        -I|-J) mark="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
                        -I?*|-J?*) mark="${1#-?}"; shift ;;
                        -E|-L|-n|-P|-R|-S|-s|-d) shift; [ $# -gt 0 ] && shift ;;
                        -*) shift ;;
                        *) break ;;
                    esac
                done
                # With -I, what comes from stdin replaces the mark: a value the guard cannot know.
                if [ -n "$mark" ] && [ $# -gt 0 ]; then
                    for xword in "$@"; do xwords+=("${xword//"$mark"/$sign}"); done
                    set -- "${xwords[@]}"
                fi ;;
            *) break ;;
        esac
    done
    [ $# -gt 0 ] || return 0
    word="$1"; base="${word##*/}"; shift

    case "$base" in
        sh|bash|zsh|dash|ksh|fish)
            local has_c=0 operand=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    --) shift; break ;;
                    --*) shift ;;
                    # A grouped short flag with o or O (-o, -eo, -euo, -co) takes the next word
                    # as its option name (pipefail, extglob); c in the group still sets has_c.
                    -*c*[oO]*|+*c*[oO]*|-*[oO]*c*|+*[oO]*c*) has_c=1; shift; [ $# -gt 0 ] && shift ;;
                    -*c*|+*c*) has_c=1; shift ;;
                    -*[oO]*|+*[oO]*) shift; [ $# -gt 0 ] && shift ;;
                    -*|+*) shift ;;
                    *) break ;;
                esac
            done
            [ $# -gt 0 ] && operand="$1"
            if [ $has_c -eq 1 ]; then
                [ -n "$operand" ] && scan "$operand" $((depth + 1))
            elif [ -z "$operand" ]; then
                STDIN_SHELL=1
            fi ;;
        eval)
            scan "$*" $((depth + 1)) ;;
        find|gfind)
            # find ... -exec|-execdir|-ok|-okdir <command> ... ; or +   (the terminator is a word of its own)
            local -a cmd=()
            local in_exec=0 fw
            for fw in "$@"; do
                if [ $in_exec -eq 1 ]; then
                    case "$fw" in
                        ';'|'+') [ ${#cmd[@]} -gt 0 ] && check_segment "$depth" "${cmd[@]}"; cmd=(); in_exec=0 ;;
                        *) cmd+=("$fw") ;;
                    esac
                else
                    case "$fw" in -exec|-execdir|-ok|-okdir) in_exec=1 ;; esac
                fi
            done
            [ ${#cmd[@]} -gt 0 ] && check_segment "$depth" "${cmd[@]}" ;;
        swift)
            [ "${1:-}" = run ] || return 0
            shift
            while [ $# -gt 0 ]; do
                case "$1" in
                    -c|--configuration|--package-path|--scratch-path|--build-path|--cache-path|--triple|--sdk|--swift-sdk|-Xswiftc|-Xcc|-Xlinker|-Xcxx) shift; [ $# -gt 0 ] && shift ;;
                    -*) shift ;;
                    *) break ;;
                esac
            done
            case "${1:-}" in $LT) shift; check_call "$dry_env" "$via_xargs" 0 "$@" ;; esac ;;
        $LT)
            check_call "$dry_env" "$via_xargs" 0 "$@" ;;
        *'$'*)
            check_variable "$depth" "$dry_env" "$word" "$@" ;;
    esac
    return 0
}

# --- the shell reader --------------------------------------------------------------------------
# awk splits the text into segments, one per line: the depth, then the words, separated by \037;
# a newline inside a word is written \036. The text of each $(...), `...`, <(...) and >(...) is
# read the same way, one level deeper. Segments that cannot matter (no lasttrack, no $, no shell,
# no eval, no assignment) are not printed.
TOKENIZER='
function flush_word() {
    if (inw) {
        if (drop) drop = 0
        else { gsub(/\n/, "\036", word); seg = seg "\037" word; nw++ }
    }
    word = ""; inw = 0
}
function flush_seg(   low) {
    flush_word()
    if (nw) {
        low = tolower(seg)
        if (low ~ /^(\037(export|local|declare|typeset|readonly|-[a-z]+))*\037[a-z_][a-z0-9_]*\+?=/ || low ~ /lasttrack|\$/ || low ~ /(\037|\/)(sh|bash|zsh|dash|ksh|fish|eval)(\037|$)/) print depth seg
    }
    seg = ""; nw = 0; drop = 0
}
function push(t, d) { if (d <= maxd) { qn++; Q[qn] = t; QD[qn] = d } }
# Reads the word after the << at position i into HW, HT for <<-, and HQ when a part of it is quoted:
# the shell then runs nothing in the body. Returns the place after it.
function heredoc_word(i,   c, q) {
    HW = ""; HT = 0; HQ = 0; q = ""; i += 2
    if (ch[i] == "-") { HT = 1; i++ }
    while (i <= n && (ch[i] == " " || ch[i] == "\t")) i++
    while (i <= n) {
        c = ch[i]
        if (q != "") { if (c == q) q = ""; else HW = HW c }
        else if (c == "\047" || c == "\"") { q = c; HQ = 1 }
        else if (c == "\\") { i++; HW = HW ch[i]; HQ = 1 }
        else if (c ~ /[ \t\n;&|<>()]/) break
        else HW = HW c
        i++
    }
    return i
}
# The here-document body that starts at position i and ends before the line w: HE is the place after
# the body. Returns the place after that line, or 0 without one. Inside a substitution, a ) may follow w.
function heredoc_end(i, w, tabs, inside,   j, line, lead) {
    while (i <= n) {
        j = i
        while (j <= n && ch[j] != "\n") j++
        line = substr(s, i, j - i); lead = 0
        if (tabs) { lead = length(line); sub(/^\t+/, "", line); lead -= length(line) }
        if (line == w) { HE = i; return j }
        if (inside && substr(line, 1, length(w) + 1) == w ")") { HE = i; return i + lead + length(w) }
        i = j + 1
    }
    return 0
}
function paren_end(i,   level, c, q, k, e, pn, pw, pt) {
    level = 1; q = ""; pn = 0
    while (i <= n) {
        c = ch[i]
        # The text of a here-document is not code: its quotes and brackets do not count.
        if (q == "" && c == "<" && ch[i + 1] == "<") {
            if (ch[i + 2] == "<") { i += 3; continue }
            i = heredoc_word(i); pn++; pw[pn] = HW; pt[pn] = HT; continue
        }
        if (q == "" && c == "\n" && pn) {
            for (k = 1; k <= pn; k++) { e = heredoc_end(i + 1, pw[k], pt[k], 1); if (e) i = e }
            pn = 0
            if (ch[i] == "\n") i++
            continue
        }
        if (q != "") {
            if (c == "\\" && q == "\"") { i += 2; continue }
            if (c == q) q = ""
        } else if (c == "\\") { i += 2; continue }
        else if (c == "\047" || c == "\"") q = c
        else if (c == "(") level++
        else if (c == ")") { level--; if (level == 0) return i }
        i++
    }
    return n + 1
}
function tick_end(i,   c) {
    while (i <= n) {
        c = ch[i]
        if (c == "\\") { i += 2; continue }
        if (c == "`") return i
        i++
    }
    return n + 1
}
# The $(...) and `...` between two positions of a here-document body that the shell expands. Quotes mean
# nothing there: the one of a lone apostrophe would hide what follows it.
function push_expanded(i, last, d,   j) {
    while (i <= last) {
        if (ch[i] == "\\") { i += 2; continue }
        if (ch[i] == "$" && ch[i + 1] == "(") { j = paren_end(i + 2); push(substr(s, i + 2, j - i - 2), d); i = j + 1; continue }
        if (ch[i] == "`") { j = tick_end(i + 1); push(substr(s, i + 1, j - i - 1), d); i = j + 1; continue }
        i++
    }
}
function tokenize(text, d,   i, j, k, c, nx, e, hn, hw, ht, hq) {
    hn = 0
    s = text; n = split(s, ch, ""); depth = d
    word = ""; inw = 0; drop = 0; seg = ""; nw = 0
    i = 1
    while (i <= n) {
        c = ch[i]; nx = (i < n) ? ch[i + 1] : ""
        if (c == "\n" && hn) {
            # The here-documents that start on this line: each body is read on its own, so a lone quote
            # in it ends with it.
            flush_seg()
            for (k = 1; k <= hn; k++) {
                e = heredoc_end(i + 1, hw[k], ht[k], 0)
                if (e) {
                    push(substr(s, i + 1, HE - i - 1), d)
                    if (!hq[k]) push_expanded(i + 1, HE - 1, d + 1)
                    i = e
                }
            }
            hn = 0
            if (ch[i] == "\n") i++
            continue
        }
        if (c == " " || c == "\t") flush_word()
        else if (c == "(" && inw && word ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=$/) {
            # An array is a value, not a command: its words, without their quotes, in one word.
            j = paren_end(i + 1); push_expanded(i + 1, j - 1, d + 1)
            k = substr(s, i + 1, j - i - 1); gsub(/\\\n/, " ", k); gsub(/["\047\\]/, "", k); gsub(/\n/, " ", k)
            word = word " " k; i = j + 1; continue
        }
        else if (c == "\n" || c == ";" || c == "&" || c == "|" || c == "(" || c == ")") flush_seg()
        else if (c == "#" && !inw) { while (i <= n && ch[i] != "\n") i++; continue }
        else if ((c == "<" || c == ">") && nx == "(") {
            j = paren_end(i + 2); push(substr(s, i + 2, j - i - 2), d + 1)
            word = word "$"; inw = 1; i = j + 1; continue
        }
        else if (c == "<" && nx == "<" && ch[i + 2] != "<") {
            if (inw && word ~ /^[0-9]+$/) { word = ""; inw = 0 } else flush_word()
            i = heredoc_word(i); hn++; hw[hn] = HW; ht[hn] = HT; hq[hn] = HQ; continue
        }
        else if (c == "<" || c == ">") {
            # A redirection: drop a file-descriptor number before it and the target after it.
            if (inw && word ~ /^[0-9]+$/) { word = ""; inw = 0 } else flush_word()
            while (i < n && (ch[i + 1] == "<" || ch[i + 1] == ">" || ch[i + 1] == "&" || ch[i + 1] == "-")) i++
            drop = 1
        }
        else if (c == "\\") {
            if (nx != "\n") { word = word nx; inw = 1 }
            i += 2; continue
        }
        else if (c == "\047") {
            k = index(substr(s, i + 1), "\047")
            if (k == 0) { word = word substr(s, i + 1); i = n + 1 }
            else { word = word substr(s, i + 1, k - 1); i = i + k + 1 }
            inw = 1; continue
        }
        else if (c == "\"") {
            inw = 1; i++
            while (i <= n) {
                c = ch[i]
                if (c == "\"") break
                if (c == "\\") {
                    nx = ch[i + 1]
                    if (nx == "\"" || nx == "\\" || nx == "$" || nx == "`") word = word nx
                    else if (nx != "\n") word = word c nx
                    i += 2; continue
                }
                if (c == "$" && ch[i + 1] == "(") {
                    j = paren_end(i + 2); push(substr(s, i + 2, j - i - 2), d + 1)
                    word = word "$"; i = j + 1; continue
                }
                if (c == "`") {
                    j = tick_end(i + 1); push(substr(s, i + 1, j - i - 1), d + 1)
                    word = word "$"; i = j + 1; continue
                }
                word = word c; i++
            }
        }
        else if (c == "$" && nx == "(") {
            j = paren_end(i + 2); push(substr(s, i + 2, j - i - 2), d + 1)
            word = word "$"; inw = 1; i = j + 1; continue
        }
        else if (c == "$" && nx == "\047") {
            # ANSI-C quoting, a $ before a quoted string: a backslash escape is one character.
            i += 2; inw = 1
            while (i <= n && ch[i] != "\047") {
                if (ch[i] == "\\") {
                    nx = ch[i + 1]
                    word = word (nx == "n" ? "\n" : (nx == "t" ? "\t" : nx))
                    i += 2; continue
                }
                word = word ch[i]; i++
            }
            i++; continue
        }
        else if (c == "`") {
            j = tick_end(i + 1); push(substr(s, i + 1, j - i - 1), d + 1)
            word = word "$"; inw = 1; i = j + 1; continue
        }
        else { word = word c; inw = 1 }
        i++
    }
    flush_seg()
}
BEGIN {
    maxd = ENVIRON["GUARD_MAX_DEPTH"] + 0
    qn = 0
    push(ENVIRON["GUARD_TEXT"], ENVIRON["GUARD_DEPTH"] + 0)
    for (qi = 1; qi <= qn; qi++) tokenize(Q[qi], QD[qi])
}'

# scan <text> <depth>: checks every segment of the text.
scan() {
    [ "$2" -gt "$MAX_DEPTH" ] && return 0
    local line k pass word
    local -a w lines=()
    while IFS= read -r line; do lines+=("$line"); done < <(GUARD_TEXT="$1" GUARD_DEPTH="$2" GUARD_MAX_DEPTH="$MAX_DEPTH" awk "$TOKENIZER" </dev/null)
    # The values first: a function may use one that is given after it.
    for pass in values commands; do
        for line in ${lines[@]+"${lines[@]}"}; do
            case "$pass$line" in values*=*|values*"${US}for$US"*|commands*) ;; *) continue ;; esac
            IFS="$US" read -r -a w <<<"$line"
            [ ${#w[@]} -ge 2 ] || continue
            for ((k = 1; k < ${#w[@]}; k++)); do
                case "${w[k]}" in *"$NL_CODE"*) w[k]="${w[k]//$NL_CODE/$'\n'}" ;; esac
                [ $pass = values ] && case "${w[k]}" in [A-Za-z_]*=*) [ "$RESOLVING" = 0 ] && remember "${w[k]}" ;; esac
            done
            if [ $pass = commands ]; then check_segment "${w[@]}"; continue; fi
            # A loop gives its variable one value after the other.
            for ((k = 1; k + 3 < ${#w[@]}; k++)); do
                [ "${w[k]}" = for ] && [ "${w[k + 2]}" = in ] || continue
                for word in "${w[@]:k + 3}"; do VAR_NAMES+=("${w[k + 1]}"); VAR_VALUES+=("$word"); done
                break
            done
        done
    done
}

# --- main --------------------------------------------------------------------------------------
input="$(cat)"
# Fast path: a command that does not mention lasttrack, in any case and with quotes and
# backslashes taken out, needs no reading.
printf '%s' "$input" | tr -d "\\\\\"'" | grep -qi lasttrack || exit 0

command_text="$(printf '%s' "$input" | plutil -extract tool_input.command raw -o - - 2>/dev/null)"
status=$?
if [ $status -ne 0 ] && command -v jq >/dev/null 2>&1; then
    command_text="$(printf '%s' "$input" | jq -er '.tool_input.command | strings' 2>/dev/null)"
    status=$?
fi
[ $status -eq 0 ] || ask "$REASON_UNREAD"

# The arming words in one command, the flags in any place. A --dry-run counts only in the same quotes: one
# that comes after them may belong to something else.
[ -n "$(printf '%s' "$command_text" | grep -oiE 'lasttrack[^;&|]*' \
    | grep -iE '(shutdown[[:space:]]([^;&|]*[[:space:]])?arm([^[:alnum:]_-]|$)|endAction)' \
    | grep -viE "^lasttrack[^\"']*[[:space:]]--dry-run")" ] && SAYS_ARM=1
# The word that arms, standing alone, wherever it is: a file named EndAction.swift does not count.
printf '%s' "$command_text" | grep -qiE "(^|[[:space:]\"'(=])(arm|endAction)(\$|[[:space:]\"');&|])" && SAYS_WORD=1
scan "$command_text" 0
[ -n "$REASON" ] && ask "$REASON"
[ "$STDIN_SHELL" = 1 ] && ask "$REASON_STDIN"
exit 0
