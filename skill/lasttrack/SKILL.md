---
name: lasttrack
description: Read and drive Last Track, a macOS menu-bar app that shows which coding agents are working (Claude Code, Codex, and other agent tools seen by their process) and holds the Mac awake or ends the day for it (shut down or sleep when every agent is done; keep it awake with the lid closed; keep it awake for a set time with no agent). Use when the user asks who or what is running right now, to keep the Mac awake for a while or lid closed for a long task, to turn the Mac off or put it to sleep once the agents finish, to wait until all agents are idle, to read or change Last Track's settings, or to check that Last Track is set up. Never arm the end action unless the user asked for it.
---

# Last Track

`lasttrack` is a command-line client for the Last Track menu-bar app. It reports which agents are working (Claude Code sessions and their subagents, Codex sessions, and other agent tools seen by their process) and flips the app's switches: the end action, the lid-closed switch and the manual hold. Run it through Bash. Text meant for people is in English or French, by the same language setting as the app; add `--json` for a stable one-line JSON you can parse, whose text fields (`detail`, `problem`, `notes`, ...) are always in English. Messages on stderr are for people and are not a contract: a warning or note the CLI writes follows the language setting even with `--json`, while a refusal reason the app gives (exit 3) is in English with `--json`. Decide from the exit code and the JSON, not from stderr wording.

## The rules

1. **Arming the end action means the Mac shuts down, or goes to sleep, after the last agent finishes.** Run `lasttrack shutdown arm` only when the user explicitly asked for that. Never arm it on your own initiative, never as a "cleanup" step, never because a task is long or the user said they are going to bed without asking for a shutdown or a sleep. When unsure, ask. Always name the action: `lasttrack shutdown arm --action shutdown`, or `--action sleep` when the user says sleep. The action is saved, so a plain `shutdown arm` repeats whichever action was armed or chosen last, which may not be what the user asks for now. Never pick `sleep` to be "safer" without being asked. If the user changes their mind, run `lasttrack shutdown disarm` (or `cancel` during the countdown).
2. **Do not change a switch or a setting the user did not mention.** `awake on` keeps the Mac running with the lid closed, which heats a bag and drains a battery. `hold` keeps it awake with no agent at all. Turn them on only when the user asks. If a long unattended run looks like it needs one, suggest it instead of doing it. Say in your reply that it is on, and turn it off (`awake off`, `hold off`) when they ask or when the task they gave it for is over and they did not say to leave it. The same goes for `config set`: change a setting only when asked, and say which one.
3. **"Keep the Mac awake for two hours" is a manual hold:** `lasttrack hold for 2h`. It needs no agent to be working and ends by itself. Use `awake on` instead when the question is "keep it awake lid closed while the agents work". A hold keeps the Mac from idle sleep; with the lid closed it holds only if the lid-closed switch (`awake on`) is also on, and both stop at the battery floor, on a hot Mac or at the lid time limit.
4. **Decide from the exit code and the JSON**, not from the wording of messages.

Reading (`status`, `agents`, `wait`, `doctor`, `config list`, `config get`) is always safe.

Separately from the lid switch, the app keeps the Mac from going to idle sleep whenever agents work (plus 60 s), on AC or on battery above the battery floor, unless the user turned that off. It needs no permission. Do not turn it off on your own; `lasttrack awake idle off|on` is for when the user asks.

## Commands

| Command | Does | Needs the app |
|---|---|---|
| `lasttrack status [--json]` | App state, both switches, power readings, working agents | no (scans by itself, says `app: notRunning`) |
| `lasttrack agents [--json]` | Working agents and waiting sessions only | no |
| `lasttrack awake on [--always]` | Keep the Mac awake lid closed. Default scope: only while agents work (plus 60 s). `--always`: whenever the switch is on, until the next `off` or until the end action sleep fires | yes |
| `lasttrack awake off` | Release it. The scope goes back to "while agents work", so a later plain `awake on` never holds for ever | yes |
| `lasttrack awake idle on\|off` | Idle-sleep prevention while agents work (on by default, no permission needed). Independent of the lid switch | yes |
| `lasttrack shutdown arm [--grace <s>] [--action shutdown\|sleep]` | Arm the end action. After the last agent has been idle for the grace period (default 120 s, 0 to 3600) a 60 s countdown starts, then the Mac is asked to shut down (or sleeps with `--action sleep`); the app never forces a shutdown, and without the Automation permission a shutdown becomes a sleep. One-shot: it is disarmed once it has fired. Arming with no agent working waits for work to start first. `--action` also becomes the saved setting, and a plain `shutdown arm` uses the saved setting (always pass `--action`); a change of action is refused (exit 3) while a countdown runs | yes |
| `lasttrack shutdown disarm` | Disarm | yes |
| `lasttrack shutdown cancel` | Stop a running countdown and disarm | yes |
| `lasttrack hold on` | Manual hold until `hold off` (or until the app quits: it is never saved) | yes |
| `lasttrack hold for <duration>` | Manual hold for `30m`, `2h`, `1h30m` or `1h30` (1 minute to 24 hours) | yes |
| `lasttrack hold until <HH:MM>` | Manual hold until the next time the clock shows that (24-hour clock, within 24 hours) | yes |
| `lasttrack hold off` | Stop the manual hold | yes |
| `lasttrack config list [--json]` | Every setting and its value | no (reads the settings file when the app is not running) |
| `lasttrack config get <key> [--json]` | One setting | no (same) |
| `lasttrack config set <key> <value> [--json]` | Change one setting; validated like the Settings window, applied on the app's next tick | yes |
| `lasttrack wait [--timeout <s>]` | Block until no work is present, then print a line and exit 0 | no |
| `lasttrack doctor [--json]` | Sudoers rule, Apple-event permission, login item, versions, the Claude Code folders scanned, notification permission, password-after-sleep | yes (partial output without) |
| `lasttrack --version`, `--help` | | no |

Commands that need the app start it when it is installed in `~/Applications` or `/Applications`, wait up to about 15 s, and retry (never with `--dry-run`).

Everything counts the session that calls it: `wait`, `work.present`, `agentCount` and `sessionCount`. From inside a Claude Code session that is busy (yours, while you run the command), `wait` never returns and polling until `agentCount` is 0 never ends. To wait for the other sessions from inside a session, poll `lasttrack agents --json` until no entry of `sessions` has an `id` other than your own (`$CLAUDE_CODE_SESSION_ID`; its `pid` is `$CLAUDE_PID`). To act once everything, your own session included, is done, start `lasttrack wait` from a detached script instead, for example `nohup sh -c 'lasttrack wait && <next step>' >/dev/null 2>&1 &`: it returns after your session has ended its turn.

`--json` also works on `awake`, `shutdown`, `hold`, `config` and `doctor`. A switch command (`awake`, `shutdown`, `hold`) answers with the resulting status (same shape as `status`). `config set` answers with the setting as the app now holds it: `{"key":"grace","value":300}`.

Arming a Mac that is already armed keeps the grace already set: when `--grace` differs, the CLI says it is already armed and that the new `--grace` was ignored (with `--json`: on stderr, and the reply has `"graceIgnored": true`) and exits 0; tell the user, do not disarm and re-arm on your own.

A manual hold lives in the app's memory only: quitting or relaunching the app ends it. `hold on` while one runs replaces it (the new end counts from now). `wait` and `work.present` are about agents' work and do not include a manual hold; read `manualHold.active` in `status --json` for that. An armed end action does wait for a manual hold.

## Settings

`lasttrack config list` prints every setting by section, with the key to use in `config get` and `config set`. The keys, with their values:

| Key | Values |
|---|---|
| `endAction` | `shutdown` (default) or `sleep` |
| `grace` | seconds, 0 to 3600 (default 120) |
| `batteryFloor` | percent, 5 to 95 (default 15); anything under 5 is refused |
| `waitingPatience` | seconds, 0 to 86400 (default 600) |
| `lidHoldCapHours` | hours, 1 to 72, or 0 for no limit (default 12): a continuous lid-closed hold longer than this is released with the state `releasedTimeLimit` |
| `keepAwakeWhileWorking`, `keepDisplayOn`, `lockOnLidClose`, `countdownSound` | `on` or `off` (also `true`/`false`, `yes`/`no`, `1`/`0`) |
| `notifications` | `on` or `off`. The CLI never asks macOS for permission: only the Settings window does (`doctor` shows the state). Until it has been asked there, `config set notifications on` is refused (exit 3): tell the user to turn notifications on in Settings |
| `notifyAllDone`, `notifyWaiting`, `notifyLidReleased`, `notifyEndActionCancelled`, `notificationsHideNames` | `on` or `off` |
| `customAgentNames` | command names to watch by their process, comma-separated (up to 16); an empty string clears the list |
| `extraClaudeRoots` | Claude Code folders used with `CLAUDE_CONFIG_DIR`, comma-separated absolute or `~/` paths (up to 7); an empty string clears the list |
| `language` | `system`, `en` or `fr` |

The lid-closed switch, its scope and the idle-sleep prevention keep their own commands (`awake ...`). A value that is not valid exits 2 before the app is contacted, with the rule on stderr. `config set` while a countdown runs refuses a change of `endAction` (exit 3). `config set` always needs the app; `list` and `get` do not. An app older than the client does not know `config`: `list` and `get` then read the settings file too (`app` is `notRunning`), while `set` exits 2.

`config list --json`: `{"app":"running","schema":1,"settings":{"endAction":"shutdown","grace":120,...}}` with every key present (`app` is `notRunning` when read from the settings file). Numbers are numbers, switches booleans, lists arrays of strings.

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
  "lidAwake": {"enabled": true, "scope": "agents", "state": "holding", "detail": "<text>", "problem": null,
               "capHours": 12},
  "idleSleep": {"setting": true, "state": "holding", "prevented": true,
                "detail": "<text>"},
  "shutdown": {"state": "armed", "endAction": "shutdown", "willSleep": false, "detail": "<text>",
               "graceSeconds": 120, "secondsLeft": null, "pendingFallback": null},
  "manualHold": {"active": true, "endsAt": "2026-12-06T04:00:00Z", "secondsLeft": 7140, "detail": "<text>"},
  "display": {"setting": false, "held": false},
  "power": {"onBattery": false, "batteryPercent": 82, "thermal": "nominal",
            "lidClosed": false, "sleepDisabled": true, "batteryUnreadable": false,
            "externalDisplayConnected": false},
  "sessions": [
    {"id": "…", "pid": 11773, "name": "my-project", "status": "busy",
     "since": "2026-12-06T00:55:00Z", "elapsedSeconds": 3840, "cwd": "/path/to/my-project",
     "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
     "tool": "claudeCode", "source": "sessionFile", "profile": ".claude",
     "children": [{"id": "a0000000000000001", "name": "build:scan", "kind": "workflow",
                   "phase": "Build", "since": "2026-12-06T01:00:00Z", "elapsedSeconds": 3600}]}
  ],
  "waiting": [{"id": "…", "pid": 3220, "name": "other-project", "since": "…", "elapsedSeconds": 120,
               "waitingFor": "input needed", "tool": "claudeCode", "profile": ".claude"}]
}
```

- `app`: `running` or `notRunning`. When `notRunning`, `dryRun`, `lidAwake`, `idleSleep`, `shutdown`, `manualHold`, `display` and `power` are `null` and only the agents are real.
- `work.present` is the answer to "is anything still working": true when a session is busy or has running subagents or background shells, or when a session started waiting for the user less than 10 minutes ago. `agentCount` = working sessions + their running subagents. `uncertainCount` counts live sessions whose state cannot be told (unknown status, a session file in a format Last Track does not know, a Codex turn open with no sign of life, or a session that says busy while the processes it started used no CPU and its transcript did not grow for 30 minutes); `scanFailed` is true when the sessions could not be read. Either one holds the shutdown off (it never starts the grace period) without counting as work, so `present` can be false while the shutdown still waits.
- `work.waitingHoldSeconds`: seconds until the last waiting session stops counting as work, `null` when none counts. With no agent at work it explains a `present: true`: the status text then says that nobody is working and how long the waiting session still counts, and an armed shutdown says that it is waiting for that to end before its grace period starts.
- `lidAwake.state`: `off`, `needsPermission`, `ready` (on, no agent, nothing held), `holding`, `releasedBattery`, `releasedThermal`, `releasedTimeLimit` (held longer than `capHours`; the switch stays on and turning it on again starts a new count). `capHours` is `lidHoldCapHours`, 0 for no limit. `scope`: `agents` or `always`. It controls SleepDisabled only. `problem` (text for people, else `null`) says SleepDisabled is not what the switch asks: a failing write (retried after 2, 4, 8 ... up to 60 s) or a release that did not take. Relay it.
- `idleSleep`: idle-sleep prevention while agents work. `setting` is the user's choice (`awake idle on|off`), `prevented` is true while the Mac is being kept from idle sleep right now. `state`: `off` (setting off), `ready` (no work), `holding`, `releasedBattery` (on battery under the floor, or a battery that cannot be read), `releasedThermal`.
- `power.batteryUnreadable`: a battery exists but its charge could not be read; after a few such readings both holds are released.
- `shutdown.state`: `disarmed`, `waitingForAgent` (armed, no work seen yet), `armed`, `countdown` (`secondsLeft` is set). `graceSeconds` is set while armed or counting. `shutdown.endAction` is `shutdown` or `sleep`: what the switch does, armed or not. `shutdown.willSleep` is true when the Mac will really be put to sleep: `endAction` is `sleep`, or it is `shutdown` while the Automation permission is not granted. `detail` is worded for what will happen. An older app does not send `willSleep`; read it as `endAction == sleep` then. (The key is still called `shutdown` for compatibility.)
- `manualHold`: `active` is true while a manual hold runs; `endsAt` and `secondsLeft` are `null` for a hold with no end, and also when none runs.
- `display`: `setting` is `keepDisplayOn`, `held` is true while the display is being kept on.
- `shutdown.pendingFallback`: `{"pid": …, "firedAt": "…"}` right after a shutdown fired, while a helper may still put the Mac to sleep if an app refused the shutdown (`detail` then says the Mac will sleep in N seconds if it is still on). `lasttrack shutdown cancel` stops it. Otherwise `null`.
- `power.thermal`: `nominal`, `fair`, `serious`, `critical`.
- `sessions` are working sessions only, longest-running first; `children` likewise. `tool` is `claudeCode`, `codex` or `other`. `source` says how it is known: `sessionFile` (Claude Code's own file, the most precise), `rollout` (a Codex rollout file) or `process` (an agent tool seen only by its process: its `since` is when the process started, it counts as working while its process tree uses CPU, and it stops counting after 10 quiet minutes). `profile` is the Claude Code folder name (`.claude`, `.claude-work`) and is `null` for other tools; sessions started with a custom `CLAUDE_CONFIG_DIR` are found under it. A child `kind` is `agent` (Agent-tool subagent) or `workflow`. `phase` is `null` for plain subagents.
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
 "claudeVersion": "2.1.337", "dryRun": false, "ownsSleepDisabled": false, "bootResetInstalled": true, "notes": [],
 "notificationAuthorization": "notDetermined", "claudeRoots": ["/Users/me/.claude"], "passwordRequiredImmediately": true}
```

`privilegeRule`: `installed`, `missing`, `unknown`. `appleEventPermission`: `granted`, `denied`, `wouldPrompt`, `unknown`. `loginItem`: `enabled`, `disabled`, `unknown`. `dryRun: true` means the app only logs its system actions. `notificationAuthorization`: `notDetermined`, `authorized`, `denied`, `unavailable` (`null` when the app could not tell). `claudeRoots` lists the Claude Code folders scanned, default first. `passwordRequiredImmediately` is whether the Mac asks for the password at once after sleep or the screen saver (`null` when it cannot be read); when it is `false` and `lockOnLidClose` is on, a note says the lock on lid close would not ask for one.

## Typical uses

- "What is running?" run `lasttrack status` and summarize; use `--json` if you need to compare numbers.
- "Keep the Mac awake while this runs": `lasttrack awake on`. If it exits 3, report that the privilege rule is missing.
- "Keep the Mac awake for two hours" or "until 23:30": `lasttrack hold for 2h` or `lasttrack hold until 23:30`. Tell the user it is on and that `lasttrack hold off` stops it. If the Mac will sit in a bag with the lid closed, ask whether they also want `lasttrack awake on`.
- "Put the Mac to sleep when everything is done" (explicitly asked): `lasttrack shutdown arm --action sleep`, then confirm in `lasttrack status --json` that `shutdown.endAction` is `sleep` and `shutdown.state` is `armed` or `waitingForAgent`. Sleeping needs no Automation permission, so there is no consent warning to relay.
- "Which agents are running?" with several tools: read `tool` and `source` of each session; a `process` source is less precise (only "its process uses CPU").
- "Shut the Mac down when everything is done" (explicitly asked): `lasttrack shutdown arm --action shutdown`, then confirm with `lasttrack status --json` that `shutdown.endAction` is `shutdown` and `shutdown.state` is `armed` or `waitingForAgent`, and tell the user what will happen and how to cancel (`lasttrack shutdown disarm`). If the arm prints a warning (with `--json`, on stderr, in the user's language; the JSON has no `warning` key but has `automationConsent`: `granted`, `requested`, `denied` or `unknown`, when the app reported one), relay it to the user word for word: `requested` means macOS just opened an Automation dialog on the Mac that the user must answer, `denied` and `unknown` mean the Mac will go to sleep instead of shutting down (`lasttrack status` shows the same as a warning while armed, and `shutdown.willSleep` is true). The app never forces a power-off, with or without the sudoers rule.
- Before ending a long session where you armed it for the user: do nothing more. Do not disarm on your own.
