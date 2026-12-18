Read when parsing the output of `lasttrack status`, `agents` or `doctor` with `--json`, or when a command failed and you need to know what it printed where.

# Output shapes

On failure stdout stays empty and the reason is on stderr, with two exceptions: `doctor` without `--json`, when the app is unreachable, prints a partial offline report on stdout (CLI and macOS versions only) and exits 1, while `doctor --json` prints nothing on stdout then; and exit 4 prints the switch state read after the timeout.

`--json` also works on `awake`, `shutdown`, `hold`, `config` and `doctor`. A switch command (`awake`, `shutdown`, `hold`) answers with the resulting status (same shape as `status`). `config set` answers with the setting as the app now holds it: `{"key":"grace","value":300}`.

## `status --json`

One line, keys always present, unknown values `null`:

```json
{
  "schema": 1,
  "app": "running",
  "generatedAt": "<time>",
  "dryRun": false,
  "work": {"present": true, "agentCount": 11, "sessionCount": 2, "waitingCount": 1,
           "uncertainCount": 0, "scanFailed": false, "waitingHoldSeconds": null},
  "lidAwake": {"enabled": true, "scope": "agents", "state": "holding", "detail": "<text>", "problem": null,
               "capHours": 12},
  "idleSleep": {"setting": true, "state": "holding", "prevented": true,
                "detail": "<text>"},
  "shutdown": {"state": "armed", "endAction": "shutdown", "willSleep": false, "detail": "<text>",
               "graceSeconds": 120, "secondsLeft": null, "pendingFallback": null},
  "manualHold": {"active": true, "endsAt": "<time>", "secondsLeft": 7140, "detail": "<text>"},
  "display": {"setting": false, "held": false},
  "power": {"onBattery": false, "batteryPercent": 82, "thermal": "nominal",
            "lidClosed": false, "sleepDisabled": true, "batteryUnreadable": false,
            "externalDisplayConnected": false},
  "sessions": [
    {"id": "…", "pid": 11773, "name": "my-project", "status": "busy",
     "since": "<time>", "elapsedSeconds": 3840, "cwd": "/path/to/my-project",
     "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
     "tool": "claudeCode", "source": "sessionFile", "profile": ".claude",
     "children": [{"id": "a0000000000000001", "name": "build:scan", "kind": "workflow",
                   "phase": "Build", "since": "<time>", "elapsedSeconds": 3600}]}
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
 "appVersion": "<version>", "cliVersion": "<version>", "macOSVersion": "<version>",
 "claudeVersion": "<version>", "dryRun": false, "ownsSleepDisabled": false, "bootResetInstalled": true, "notes": [],
 "notificationAuthorization": "notDetermined", "claudeRoots": ["/Users/me/.claude"], "passwordRequiredImmediately": true}
```

`privilegeRule`: `installed`, `missing`, `unknown`. `appleEventPermission`: `granted`, `denied`, `wouldPrompt`, `unknown`. `loginItem`: `enabled`, `disabled`, `unknown`. `dryRun: true` means the app only logs its system actions. `notificationAuthorization`: `notDetermined`, `authorized`, `denied`, `unavailable` (`null` when the app could not tell). `claudeRoots` lists the Claude Code folders scanned, default first. `passwordRequiredImmediately` is whether the Mac asks for the password at once after sleep or the screen saver (`null` when it cannot be read); when it is `false` and `lockOnLidClose` is on, a note says the lock on lid close would not ask for one.
