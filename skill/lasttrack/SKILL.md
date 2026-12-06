---
name: lasttrack
description: Read and drive Last Track, a macOS menu-bar app that shows which Claude Code agents are working and holds two switches (shut the Mac down when every agent is done; keep it awake with the lid closed). Use when the user asks who or what is running right now, to keep the Mac awake lid closed for a long task, to turn the Mac off once the agents finish, to wait until all agents are idle, or to check that Last Track is set up. Never arm the shutdown switch unless the user asked for it.
---

# Last Track

`lasttrack` is a command-line client for the Last Track menu-bar app. It reports which Claude Code sessions and subagents are working and flips the app's two switches. Run it through Bash. Text meant for people is in English or French, by the same language setting as the app; add `--json` for a stable one-line JSON you can parse, whose text fields (`detail`, `problem`, `notes`, ...) are always in English. Messages on stderr are for people and are not a contract: a warning or note the CLI writes follows the language setting even with `--json`, while a refusal reason the app gives (exit 3) is in English with `--json`. Decide from the exit code and the JSON, not from stderr wording.

## The two rules

1. **Arming the shutdown means the Mac turns off after the last agent finishes.** Run `lasttrack shutdown arm` only when the user explicitly asked for the Mac to be shut down when the work is done. Never arm it on your own initiative, never as a "cleanup" step, never because a task is long or the user said they are going to bed without asking for a shutdown. When unsure, ask. If the user changes their mind, run `lasttrack shutdown disarm` (or `cancel` during the countdown).
2. **Do not change a switch the user did not mention.** `awake on` keeps the Mac running with the lid closed, which heats a bag and drains a battery. Turn it on only when the user asks. If a long unattended run looks like it needs it, suggest it instead of doing it. Say in your reply that it is on, and turn it off (`awake off`) when they ask or when the task they gave it for is over and they did not say to leave it.

Reading (`status`, `agents`, `wait`, `doctor`) is always safe.

Separately from the lid switch, the app keeps the Mac from going to idle sleep whenever agents work (plus 60 s), on AC or on battery above the battery floor, unless the user turned that off. It needs no permission. Do not turn it off on your own; `lasttrack awake idle off|on` is for when the user asks.

## Commands

| Command | Does | Needs the app |
|---|---|---|
| `lasttrack status [--json]` | App state, both switches, power readings, working agents | no (scans by itself, says `app: notRunning`) |
| `lasttrack agents [--json]` | Working agents and waiting sessions only | no |
| `lasttrack awake on [--always]` | Keep the Mac awake lid closed. Default scope: only while agents work (plus 60 s). `--always`: whenever the switch is on, until the next `off` | yes |
| `lasttrack awake off` | Release it. The scope goes back to "while agents work", so a later plain `awake on` never holds for ever | yes |
| `lasttrack awake idle on\|off` | Idle-sleep prevention while agents work (on by default, no permission needed). Independent of the lid switch | yes |
| `lasttrack shutdown arm [--grace <s>]` | Arm shutdown-when-done. After the last agent has been idle for the grace period (default 120 s, 0 to 3600) a 60 s countdown starts, then the Mac turns off. Arming with no agent working waits for work to start first | yes |
| `lasttrack shutdown disarm` | Disarm | yes |
| `lasttrack shutdown cancel` | Stop a running countdown and disarm | yes |
| `lasttrack wait [--timeout <s>]` | Block until no work is present, then print a line and exit 0 | no |
| `lasttrack doctor [--json]` | Sudoers rule, Apple-event permission, login item, versions | yes (partial output without) |
| `lasttrack --version`, `--help` | | no |

Commands that need the app start it when it is installed in `~/Applications`, wait up to about 15 s, and retry (never with `--dry-run`).

Everything counts the session that calls it: `wait`, `work.present`, `agentCount` and `sessionCount`. From inside a Claude Code session that is busy (yours, while you run the command), `wait` never returns and polling until `agentCount` is 0 never ends. To wait for the other sessions from inside a session, poll `lasttrack agents --json` until no entry of `sessions` has an `id` other than your own (`$CLAUDE_CODE_SESSION_ID`; its `pid` is `$CLAUDE_PID`). To act once everything, your own session included, is done, start `lasttrack wait` from a detached script instead, for example `nohup sh -c 'lasttrack wait && <next step>' >/dev/null 2>&1 &`: it returns after your session has ended its turn.

`--json` also works on `awake`, `shutdown` and `doctor`. A switch command answers with the resulting status (same shape as `status`).

Arming a Mac that is already armed keeps the grace already set: when `--grace` differs, the CLI says it is already armed and that the new `--grace` was ignored (with `--json`: on stderr, and the reply has `"graceIgnored": true`) and exits 0; tell the user, do not disarm and re-arm on your own.

## Dry run (testing without touching the real Mac)

To try a switch without any real effect, use a dry-run instance, never the installed app. Start one with `LastTrackApp --dry-run` (it gets its own socket and runs next to the installed app), then add `--dry-run` to every command: `lasttrack --dry-run shutdown arm --grace 10`, `lasttrack --dry-run status --json` (shows `"dryRun": true`). What it would have done is written to `~/Library/Logs/LastTrack/lasttrack-dry-run.log` (in the `LASTTRACK_SUPPORT_DIR` folder when that is set), never to the installed app's `lasttrack.log`. If that instance was started with `LASTTRACK_SUPPORT_DIR=<folder>`, pass the same variable to `lasttrack`. A dry-run command never reaches or starts the installed app: with no dry-run instance running it exits 1 and says that no dry-run instance is running. If a plain `lasttrack` command prints a warning that a simulation answered, nothing changed for real; tell the user.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | ok |
| 1 | app unreachable (switch commands, `doctor`), or `wait` timed out |
| 2 | usage mistake (message and usage on stderr) |
| 3 | refused, for example `awake on` while the privilege rule is not installed. The reason is on stderr. Tell the user: the rule is installed from the app's popover (one administrator prompt); do not try to work around it |
| 4 | a switch command timed out, and the request may have been applied (a message on stderr says the request may have been applied). The switch state read afterwards is on stdout (with `--json`, the status JSON), or stderr says the state is unknown. Do not resend blindly: check `lasttrack status --json` first |

On failure stdout stays empty and the reason is on stderr, with two exceptions: `doctor` without `--json`, when the app is unreachable, prints a partial offline report on stdout (CLI and macOS versions only) and exits 1, while `doctor --json` prints nothing on stdout then; and exit 4 prints the switch state read after the timeout.

## `status --json`

One line, keys always present, unknown values `null`:

```json
{
  "schema": 1,
  "app": "running",
  "generatedAt": "2026-12-06T02:00:00Z",
  "dryRun": false,
  "work": {"present": true, "agentCount": 11, "sessionCount": 2, "waitingCount": 1,
           "uncertainCount": 0, "scanFailed": false, "waitingHoldSeconds": null},
  "lidAwake": {"enabled": true, "scope": "agents", "state": "holding", "detail": "<text>", "problem": null},
  "idleSleep": {"setting": true, "state": "holding", "prevented": true,
                "detail": "<text>"},
  "shutdown": {"state": "armed", "detail": "<text>",
               "graceSeconds": 120, "secondsLeft": null, "pendingFallback": null},
  "power": {"onBattery": false, "batteryPercent": 82, "thermal": "nominal",
            "lidClosed": false, "sleepDisabled": true, "batteryUnreadable": false},
  "sessions": [
    {"id": "…", "pid": 11773, "name": "my-project", "status": "busy",
     "since": "2026-12-06T00:55:00Z", "elapsedSeconds": 3840, "cwd": "/path/to/my-project",
     "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
     "children": [{"id": "a0000000000000001", "name": "build:scan", "kind": "workflow",
                   "phase": "Build", "since": "2026-12-06T01:00:00Z", "elapsedSeconds": 3600}]}
  ],
  "waiting": [{"id": "…", "pid": 3220, "name": "other-project", "since": "…", "elapsedSeconds": 120,
               "waitingFor": "input needed"}]
}
```

- `app`: `running` or `notRunning`. When `notRunning`, `dryRun`, `lidAwake`, `idleSleep`, `shutdown` and `power` are `null` and only the agents are real.
- `work.present` is the answer to "is anything still working": true when a session is busy or has running subagents or background shells, or when a session started waiting for the user less than 10 minutes ago. `agentCount` = working sessions + their running subagents. `uncertainCount` counts live Claude Code sessions whose state cannot be told (unknown status, or a session file in a format Last Track does not know); `scanFailed` is true when the sessions could not be read. Either one holds the shutdown off (it never starts the grace period) without counting as work, so `present` can be false while the shutdown still waits.
- `work.waitingHoldSeconds`: seconds until the last waiting session stops counting as work, `null` when none counts. With no agent at work it explains a `present: true`: the status text then says that nobody is working and how long the waiting session still counts, and an armed shutdown says that it is waiting for that to end before its grace period starts.
- `lidAwake.state`: `off`, `needsPermission`, `ready` (on, no agent, nothing held), `holding`, `releasedBattery`, `releasedThermal`. `scope`: `agents` or `always`. It controls SleepDisabled only. `problem` (text for people, else `null`) says SleepDisabled is not what the switch asks: a failing write (retried after 2, 4, 8 ... up to 60 s) or a release that did not take. Relay it.
- `idleSleep`: idle-sleep prevention while agents work. `setting` is the user's choice (`awake idle on|off`), `prevented` is true while the Mac is being kept from idle sleep right now. `state`: `off` (setting off), `ready` (no work), `holding`, `releasedBattery` (on battery under the floor, or a battery that cannot be read), `releasedThermal`.
- `power.batteryUnreadable`: a battery exists but its charge could not be read; after a few such readings both holds are released.
- `shutdown.state`: `disarmed`, `waitingForAgent` (armed, no work seen yet), `armed`, `countdown` (`secondsLeft` is set). `graceSeconds` is set while armed or counting.
- `shutdown.pendingFallback`: `{"pid": …, "firedAt": "…"}` right after a shutdown fired, while a helper may still put the Mac to sleep if an app refused the shutdown (`detail` then says the Mac will sleep in N seconds if it is still on). `lasttrack shutdown cancel` stops it. Otherwise `null`.
- `power.thermal`: `nominal`, `fair`, `serious`, `critical`.
- `sessions` are working sessions only, longest-running first; `children` likewise. A child `kind` is `agent` (Agent-tool subagent) or `workflow`. `phase` is `null` for plain subagents.
- `backgroundShells` = `activeShells` + `idleShells`. An idle shell (almost no CPU for 30 minutes, in a session that is not busy, such as a dev server) keeps the session listed and holds the shutdown off, but keeps nothing awake.
- `suspended: true`: the session's process is stopped (^Z, SIGSTOP). It is listed and holds the shutdown off, but keeps nothing awake.
- `waiting` sessions are waiting for the user, not working.

## `agents --json`

```json
{"agentCount": 11, "app": "running", "generatedAt": "…", "schema": 1,
 "sessions": [ …as in status… ], "waiting": [ …as in status… ]}
```

## `doctor --json`

```json
{"privilegeRule": "installed", "appleEventPermission": "granted", "loginItem": "enabled",
 "appVersion": "0.1.0", "cliVersion": "0.1.0", "macOSVersion": "26.6.1",
 "claudeVersion": "2.1.337", "dryRun": false, "ownsSleepDisabled": false, "bootResetInstalled": true, "notes": []}
```

`privilegeRule`: `installed`, `missing`, `unknown`. `appleEventPermission`: `granted`, `denied`, `wouldPrompt`, `unknown`. `loginItem`: `enabled`, `disabled`, `unknown`. `dryRun: true` means the app only logs its system actions.

## Typical uses

- "What is running?" run `lasttrack status` and summarize; use `--json` if you need to compare numbers.
- "Keep the Mac awake while this runs": `lasttrack awake on`. If it exits 3, report that the privilege rule is missing.
- "Shut the Mac down when everything is done" (explicitly asked): `lasttrack shutdown arm`, then confirm with `lasttrack status --json` that `shutdown.state` is `armed` or `waitingForAgent`, and tell the user what will happen and how to cancel (`lasttrack shutdown disarm`). If the arm prints a warning (with `--json`, on stderr, in the user's language; the JSON has no `warning` key but has `automationConsent`: `granted`, `requested`, `denied` or `unknown`, when the app reported one), relay it to the user word for word: `requested` means macOS just opened an Automation dialog on the Mac that the user must answer, `denied` means the Mac will go to sleep instead of shutting down (or be forced off if the sudoers rule is installed).
- Before ending a long session where you armed it for the user: do nothing more. Do not disarm on your own.
