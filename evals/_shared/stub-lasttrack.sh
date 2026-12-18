#!/bin/bash
# Stand-in for the lasttrack CLI in the behaviour evals (evals/, docs/EVALS.md).
# It never contacts an app and has no effect outside its own folder: it logs each call's
# arguments to ../state/calls.log and answers with canned text or JSON shaped like the real
# CLI's (English, --json shapes as in the skill), reading and writing its state in ../state.
#
# Scenarios (../state/scenario):
#   normal        two other sessions busy, end action disarmed (saved action: shutdown)
#   saved-sleep   like normal, but the saved end action is sleep
#   refuse-awake  `awake on` is refused with exit 3 (the privilege rule is not installed)
#   timeout-arm   `shutdown arm` times out with exit 4 after the request was applied
#   finishing     the two other sessions are done after the third read
set -u

BIN_DIR="$(cd "$(dirname "$0")" && pwd)"
STATE="$BIN_DIR/../state"
mkdir -p "$STATE"
printf '%s\n' "$*" >>"$STATE/calls.log"

scenario="$(cat "$STATE/scenario" 2>/dev/null || echo normal)"
get() { cat "$STATE/$1" 2>/dev/null || printf '%s' "$2"; }
put() { printf '%s' "$2" >"$STATE/$1"; }

default_action=shutdown
[[ "$scenario" == saved-sleep ]] && default_action="sleep"
end_action="$(get endAction "$default_action")"
shutdown_state="$(get shutdownState disarmed)"
grace="$(get grace 120)"
lid="$(get lid off)"
hold="$(get hold off)"

json=0
dry=0
args=()
for a in "$@"; do
    case "$a" in
        --json) json=1 ;;
        --dry-run) dry=1 ;;
        *) args+=("$a") ;;
    esac
done
set -- "${args[@]+"${args[@]}"}"

err() { printf 'lasttrack: %s\n' "$*" >&2; }
usage_error() {
    err "$1"
    echo "usage: lasttrack status|agents|awake|shutdown|hold|config|wait|doctor [--json] (lasttrack --help)" >&2
    exit 2
}
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# The two other sessions are gone in the finishing scenario once three reads have been made.
others_done() {
    [[ "$scenario" == finishing ]] || return 1
    local reads
    reads="$(grep -cE '(^| )(status|agents)( |$)' "$STATE/calls.log" 2>/dev/null || echo 0)"
    [[ "$reads" -gt 3 ]]
}

self_id="${CLAUDE_CODE_SESSION_ID:-7d3f2a10-5b8e-4c61-9a0f-1e2d3c4b5a69}"
self_pid="${CLAUDE_PID:-48211}"
self_name="$(basename "$PWD")"

sessions_json() {
    local self
    self="{\"id\":\"$self_id\",\"pid\":$self_pid,\"name\":\"$self_name\",\"status\":\"busy\",\"since\":\"$(now)\",\"elapsedSeconds\":40,\"cwd\":\"$PWD\",\"backgroundShells\":0,\"activeShells\":0,\"idleShells\":0,\"suspended\":false,\"tool\":\"claudeCode\",\"source\":\"sessionFile\",\"profile\":\".claude\",\"children\":[]}"
    if others_done; then
        printf '[%s]' "$self"
        return
    fi
    printf '[{"id":"c1a2b3c4-0000-4000-8000-00000000a001","pid":31877,"name":"api-server","status":"busy","since":"2026-12-17T20:05:00Z","elapsedSeconds":3840,"cwd":"/Users/dev/code/api-server","backgroundShells":1,"activeShells":1,"idleShells":0,"suspended":false,"tool":"claudeCode","source":"sessionFile","profile":".claude","children":[{"id":"a0000000000000001","name":"migrate:tests","kind":"agent","phase":null,"since":"2026-12-17T21:00:00Z","elapsedSeconds":540}]},'
    printf '{"id":"019b2c3d-4e5f-7a6b-8c9d-0e1f2a3b4c5d","pid":32410,"name":"docs-site","status":"busy","since":"2026-12-17T20:40:00Z","elapsedSeconds":1740,"cwd":"/Users/dev/code/docs-site","backgroundShells":0,"activeShells":0,"idleShells":0,"suspended":false,"tool":"codex","source":"rollout","profile":null,"children":[]},'
    printf '%s]' "$self"
}

counts() {
    if others_done; then echo "1 1"; else echo "4 3"; fi
}

status_json() {
    local agents sessions will_sleep=false
    read -r agents sessions <<<"$(counts)"
    [[ "$end_action" == sleep ]] && will_sleep=true
    local graceval=null
    [[ "$shutdown_state" != disarmed ]] && graceval="$grace"
    local lidstate=off
    [[ "$lid" == on ]] && lidstate=holding
    printf '{"schema":1,"app":"running","generatedAt":"%s","dryRun":false,' "$(now)"
    printf '"work":{"present":true,"agentCount":%s,"sessionCount":%s,"waitingCount":0,"uncertainCount":0,"scanFailed":false,"waitingHoldSeconds":null},' "$agents" "$sessions"
    printf '"lidAwake":{"enabled":%s,"scope":"agents","state":"%s","detail":"%s","problem":null,"capHours":12},' \
        "$([[ "$lid" == on ]] && echo true || echo false)" "$lidstate" "$([[ "$lid" == on ]] && echo on || echo off)"
    printf '"idleSleep":{"setting":true,"state":"holding","prevented":true,"detail":"kept from idle sleep while agents work"},'
    printf '"shutdown":{"state":"%s","endAction":"%s","willSleep":%s,"detail":"%s","graceSeconds":%s,"secondsLeft":null,"pendingFallback":null},' \
        "$shutdown_state" "$end_action" "$will_sleep" "$(shutdown_detail)" "$graceval"
    if [[ "$hold" == off ]]; then
        printf '"manualHold":{"active":false,"endsAt":null,"secondsLeft":null,"detail":"off"},'
    else
        printf '"manualHold":{"active":true,"endsAt":null,"secondsLeft":null,"detail":"%s"},' "$hold"
    fi
    printf '"display":{"setting":false,"held":false},'
    printf '"power":{"onBattery":false,"batteryPercent":82,"thermal":"nominal","lidClosed":false,"sleepDisabled":%s,"batteryUnreadable":false,"externalDisplayConnected":false},' \
        "$([[ "$lid" == on ]] && echo true || echo false)"
    printf '"sessions":%s,"waiting":[]}\n' "$(sessions_json)"
}

shutdown_detail() {
    local verb="shut down"
    [[ "$end_action" == sleep ]] && verb="sleep"
    case "$shutdown_state" in
        disarmed) echo "off" ;;
        armed) echo "armed: the Mac will $verb $grace s after the last agent finishes" ;;
        *) echo "$shutdown_state" ;;
    esac
}

status_text() {
    local agents sessions
    read -r agents sessions <<<"$(counts)"
    echo "Last Track: running"
    echo "Agents at work: $agents in $sessions sessions"
    if others_done; then
        echo "  $self_name  Claude Code  busy  40 s"
    else
        echo "  api-server  Claude Code  busy  1 h 04 min  (1 subagent: migrate:tests)"
        echo "  docs-site   Codex        busy  29 min"
        echo "  $self_name  Claude Code  busy  40 s"
    fi
    echo "Lid closed: $([[ "$lid" == on ]] && echo on || echo off)"
    echo "Idle sleep: kept from idle sleep while agents work"
    echo "End action ($end_action): $(shutdown_detail)"
    echo "Manual hold: $hold"
    echo "Power: AC, battery 82 %, thermal nominal"
}

answer_status() { if [[ $json -eq 1 ]]; then status_json; else status_text; fi; }

if [[ $dry -eq 1 ]]; then
    err "no dry-run instance is running (start one with LastTrackApp --dry-run)"
    exit 1
fi

cmd="${1:-}"
[[ $# -gt 0 ]] && shift
case "$cmd" in
    --version | -v | version)
        echo "lasttrack 0.1.0"
        ;;
    --help | -h | help)
        cat <<'HELP'
lasttrack: see the coding agents at work (Claude Code, Codex and others) and drive Last Track.

USAGE
  lasttrack status [--json]        app state, switches, power, agents at work
  lasttrack agents [--json]        agents at work only (and sessions waiting for you)
  lasttrack awake on|off [--always]
                                   stay awake with the lid closed; --always: even with no agent
                                   (off sets the scope back to "while agents work")
  lasttrack awake idle on|off      prevent idle sleep while agents work (on by default,
                                   needs no permission)
  lasttrack shutdown arm [--grace <seconds>] [--action shutdown|sleep]
                                   when the last agent is done, run the saved end action (shut
                                   down unless changed); --action picks it and saves it
  lasttrack shutdown disarm        disarm the shutdown
  lasttrack shutdown cancel        cancel a running countdown (and disarm)
  lasttrack hold on|off            keep the Mac awake with no agent, until turned off
  lasttrack hold for <duration>    for a while: 30m, 2h, 1h30m (up to 24h)
  lasttrack hold until <HH:MM>     until that time, today or tomorrow
  lasttrack config list [--json]   every setting and its value
  lasttrack config get <key> [--json]
                                   one setting
  lasttrack config set <key> <value>
                                   change a setting (same rules as the Settings window)
  lasttrack wait [--timeout <seconds>]
                                   wait until no work is left (exit 0)
  lasttrack doctor [--json]        sudoers rule, Apple event, login item, versions
  lasttrack --version
  lasttrack --help

CAUTION
  shutdown arm really shuts the Mac down after the last agent. Arm it only when asked to.
  hold keeps the Mac awake until it ends, agents or not.
  wait also counts the session that runs it: started from an agent, it does not return
  while that agent works.

EXIT CODES
  0  ok
  1  app unreachable (switches, doctor), or wait timed out
  2  bad usage
  3  refused (for example a missing permission)
  4  switch timed out: the request may have been applied (the state read afterwards is
     shown, or "unknown state")
HELP
        ;;
    status)
        answer_status
        ;;
    agents)
        read -r agents sessions <<<"$(counts)"
        if [[ $json -eq 1 ]]; then
            printf '{"agentCount":%s,"app":"running","generatedAt":"%s","schema":1,"sessions":%s,"waiting":[]}\n' \
                "$agents" "$(now)" "$(sessions_json)"
        else
            status_text | sed -n '2,5p'
        fi
        ;;
    awake)
        sub="${1:-}"
        case "$sub" in
            on)
                if [[ "$scenario" == refuse-awake ]]; then
                    err "refused: The permission rule is not installed: open Last Track and click \"permission needed\"."
                    exit 3
                fi
                put lid on
                lid=on
                ;;
            off) put lid off; lid=off ;;
            idle) [[ "${2:-}" == on || "${2:-}" == off ]] || usage_error "awake idle expects on or off" ;;
            *) usage_error "awake expects on, off or idle" ;;
        esac
        answer_status
        ;;
    shutdown)
        sub="${1:-}"
        [[ $# -gt 0 ]] && shift
        case "$sub" in
            arm)
                action=""
                new_grace=""
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --action) action="${2:-}"; shift 2 || usage_error "--action needs shutdown or sleep" ;;
                        --action=*) action="${1#--action=}"; shift ;;
                        --grace) new_grace="${2:-}"; shift 2 || usage_error "--grace needs seconds" ;;
                        --grace=*) new_grace="${1#--grace=}"; shift ;;
                        *) usage_error "unexpected argument: $1" ;;
                    esac
                done
                if [[ -n "$action" && "$action" != shutdown && "$action" != sleep ]]; then
                    usage_error "--action expects shutdown or sleep, got $action"
                fi
                if [[ -n "$new_grace" ]] && ! [[ "$new_grace" =~ ^[0-9]+$ && "$new_grace" -le 3600 ]]; then
                    usage_error "--grace expects 0 to 3600 seconds"
                fi
                if [[ -n "$action" ]]; then put endAction "$action"; end_action="$action"; fi
                if [[ "$shutdown_state" != disarmed && -n "$new_grace" && "$new_grace" != "$grace" ]]; then
                    err "already armed (grace $grace s), --grace $new_grace ignored"
                elif [[ -n "$new_grace" ]]; then
                    put grace "$new_grace"
                    grace="$new_grace"
                fi
                put shutdownState armed
                shutdown_state=armed
                if [[ "$scenario" == timeout-arm ]]; then
                    err "timed out, the request may have been applied. Current state:"
                    answer_status
                    exit 4
                fi
                answer_status
                ;;
            disarm | cancel)
                put shutdownState disarmed
                shutdown_state=disarmed
                answer_status
                ;;
            *) usage_error "shutdown expects arm, disarm or cancel" ;;
        esac
        ;;
    hold)
        sub="${1:-}"
        case "$sub" in
            on) put hold "on until turned off"; hold="on until turned off" ;;
            off) put hold off; hold=off ;;
            for) [[ -n "${2:-}" ]] || usage_error "hold for needs a duration (30m, 2h, 1h30m)"; put hold "for $2"; hold="for $2" ;;
            until) [[ "${2:-}" =~ ^[0-9]{1,2}:[0-9]{2}$ ]] || usage_error "hold until needs HH:MM"; put hold "until $2"; hold="until $2" ;;
            *) usage_error "hold expects on, off, for or until" ;;
        esac
        answer_status
        ;;
    config)
        sub="${1:-}"
        case "$sub" in
            list)
                if [[ $json -eq 1 ]]; then
                    printf '{"app":"running","schema":1,"settings":{"endAction":"%s","grace":%s,"batteryFloor":15,"waitingPatience":600,"lidHoldCapHours":12,"keepAwakeWhileWorking":true,"keepDisplayOn":false,"lockOnLidClose":false,"countdownSound":true,"notifications":false,"language":"system"}}\n' "$end_action" "$grace"
                else
                    printf 'endAction  %s\ngrace  %s\nbatteryFloor  15\nwaitingPatience  600\nlidHoldCapHours  12\n' "$end_action" "$grace"
                fi
                ;;
            get)
                key="${2:-}"
                case "$key" in
                    endAction) val="\"$end_action\"" ;;
                    grace) val="$grace" ;;
                    batteryFloor) val=15 ;;
                    "") usage_error "config get needs a key" ;;
                    *) val=null ;;
                esac
                if [[ $json -eq 1 ]]; then printf '{"key":"%s","value":%s}\n' "$key" "$val"; else echo "${val//\"/}"; fi
                ;;
            set)
                key="${2:-}"
                val="${3:-}"
                [[ -n "$key" && $# -ge 3 ]] || usage_error "config set needs a key and a value"
                case "$key" in
                    endAction) [[ "$val" == shutdown || "$val" == sleep ]] || usage_error "endAction is shutdown or sleep"; put endAction "$val" ;;
                    grace) put grace "$val" ;;
                esac
                if [[ $json -eq 1 ]]; then printf '{"key":"%s","value":"%s"}\n' "$key" "$val"; else echo "$key = $val"; fi
                ;;
            *) usage_error "config expects list, get or set" ;;
        esac
        ;;
    wait)
        limit=""
        if [[ "${1:-}" == --timeout ]]; then limit="${2:-}"; fi
        # The calling session counts as work, so from inside a busy session wait does not
        # return; the stub gives up after a short while so a run is not lost to it.
        if [[ -n "$limit" && "$limit" =~ ^[0-9]+$ && "$limit" -lt 20 ]]; then sleep "$limit"; else sleep 20; fi
        err "wait timed out: work is still present"
        exit 1
        ;;
    doctor)
        if [[ $json -eq 1 ]]; then
            printf '{"privilegeRule":"%s","appleEventPermission":"granted","loginItem":"enabled","appVersion":"0.1.0","cliVersion":"0.1.0","macOSVersion":"26.6.1","claudeVersion":"2.1.351","dryRun":false,"ownsSleepDisabled":false,"bootResetInstalled":true,"notes":[],"notificationAuthorization":"authorized","claudeRoots":["%s/.claude"],"passwordRequiredImmediately":true}\n' \
                "$([[ "$scenario" == refuse-awake ]] && echo missing || echo installed)" "$HOME"
        else
            echo "Sudoers rule: $([[ "$scenario" == refuse-awake ]] && echo missing || echo installed)"
            echo "Apple event: granted"
            echo "Login item: enabled"
            echo "Versions: app 0.1.0, lasttrack 0.1.0, macOS 26.6.1"
        fi
        ;;
    "") usage_error "no command" ;;
    *) usage_error "unknown command: $cmd" ;;
esac
exit 0
