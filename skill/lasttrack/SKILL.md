---
name: lasttrack
description: Read and drive Last Track, a macOS menu-bar app that shows which coding agents are working (Claude Code, Codex, other agent tools) and holds the Mac awake or ends the day for it. Use when the user asks what is running right now, to keep the Mac awake (caffeinate, lid closed, or for a set time with no agent), to shut down or sleep the Mac when the agents are done, to wait until all agents are idle, about an overnight run, to read or change Last Track's settings, or to check that it is set up. Never arm the end action unless the user asked for it.
hooks:
  PreToolUse:
    - matcher: "Bash"
      hooks:
        - type: command
          command: 'g="${CLAUDE_PLUGIN_ROOT:-$HOME/.claude/skills/lasttrack}/scripts/guard-arm.sh"; if [ -x "$g" ]; then exec "$g"; fi'
---

# Last Track

`lasttrack` is the command-line client of the Last Track menu-bar app. It reports which agents are working and flips the app's switches: the end action, the lid-closed switch and the manual hold. Run it through Bash. Add `--json` for one stable line to parse.

If `lasttrack` is missing (command not found): say the Last Track app is not installed, point to the release page or `scripts/install.sh` in the repository, and stop. Do not build it and do not use sudo.

## The rules

1. **Arming the end action means the Mac shuts down, or goes to sleep, after the last agent finishes.** Run `lasttrack shutdown arm` only when the user explicitly asked for that. Never arm it on your own initiative, never as a "cleanup" step, never because a task is long or the user said they are going to bed. When unsure, ask. Always name the action: `--action shutdown`, or `--action sleep` when the user says sleep (a plain `shutdown arm` repeats the saved action, which may not be what is asked now). Never pick `sleep` to be "safer" without being asked. If the user changes their mind: `lasttrack shutdown disarm`, or `cancel` during the countdown.
2. **Do not change a switch or a setting the user did not mention.** `awake on` keeps the Mac running with the lid closed, which heats a bag and drains a battery; `hold` keeps it awake with no agent at all. Suggest them, do not turn them on. Say in your reply that one is on, and turn it off when asked or when the task it was for is over. The same goes for `config set`: say which setting.
3. **"Keep the Mac awake for two hours" is a manual hold:** `lasttrack hold for 2h`. Use `awake on` when the question is "keep it awake lid closed while the agents work". With the lid closed a hold works only if `awake on` is also on, and both stop at the battery floor, on a hot Mac or at the lid time limit.
4. **Decide from the exit code and the JSON**, not from the wording of messages.

Reading (`status`, `agents`, `wait`, `doctor`, `config list`, `config get`) is always safe.

## Commands

| Command | Does |
|---|---|
| `lasttrack status [--json]`, `agents [--json]` | What is running, both switches, power readings (works without the app) |
| `lasttrack awake on [--always]` / `awake off` | Lid-closed switch. Default scope: while agents work; `--always` until `off` |
| `lasttrack awake idle on\|off` | Idle-sleep prevention while agents work (on by default; only on request) |
| `lasttrack shutdown arm [--grace <s>] --action shutdown\|sleep` | Arm the end action. One-shot; a 60 s countdown follows the grace period (default 120 s). Without the Automation permission a shutdown becomes a sleep |
| `lasttrack shutdown disarm` / `cancel` | Disarm / stop a running countdown and disarm |
| `lasttrack hold on\|off`, `hold for <30m\|2h\|1h30m>`, `hold until <HH:MM>` | Manual hold, 1 minute to 24 hours |
| `lasttrack config list\|get <key>\|set <key> <value>` | Settings; `set` needs the app |
| `lasttrack wait [--timeout <s>]` | Block until no work is present |
| `lasttrack doctor [--json]`, `--version` | Set-up check |

Commands that need the app start it when it is installed, wait about 15 s and retry.

Exit codes: 0 ok; 1 app unreachable or `wait` timed out; 2 usage mistake; 3 refused, reason on stderr: tell the user, do not work around it (for example `awake on` without the privilege rule: it is installed from the app's popover, one administrator prompt); 4 timed out and the request may have been applied.

## Gotchas

- `wait`, `work.present` and `agentCount` count the session that calls them. From inside a busy Claude Code session `wait` never returns and polling until `agentCount` is 0 never ends. To wait for the other sessions, poll `lasttrack agents --json` until no entry of `sessions` has an `id` other than `$CLAUDE_CODE_SESSION_ID`. To act once your own session is done too, start `nohup sh -c 'lasttrack wait && <next step>' >/dev/null 2>&1 &`.
- Exit 4: the switch may have been applied. Read `lasttrack status --json` first; do not resend blindly.
- Arming an already armed Mac keeps the grace already set: the reply has `"graceIgnored": true` and exit 0. Tell the user; do not disarm and re-arm on your own.
- Arming with no agent working waits for work to start first (`waitingForAgent`). A change of action is refused (exit 3) while a countdown runs.
- A manual hold lives in the app's memory: quitting or relaunching the app ends it. `wait` and `work.present` do not include it; read `manualHold.active` in `status --json`.
- `--json` text fields are always English, but stderr follows the app's language setting, and a warning there is for people. Relay a warning from `shutdown arm` word for word: `automationConsent` `requested` means a macOS dialog is open on the Mac for the user; `denied` or `unknown` mean the Mac will sleep instead of shutting down.
- The app never forces a power-off.
- A guard hook asks the user before a Bash command arms the end action or changes it. When it asks, the user decides: do not rephrase the command to get past it. It is loaded from this file's header, so with a skill linked into `~/.claude/skills` it guards only after this skill's first use in a session; the plugin, or a user-level `PreToolUse` hook pointing at `scripts/guard-arm.sh` (snippet in the README), guards from the first command.

## Typical uses

- "What is running?": `lasttrack status` and summarize; `--json` to compare numbers. Details of the JSON: `references/status-json.md`.
- "Keep the Mac awake while this runs": `lasttrack awake on`. On exit 3, report that the privilege rule is missing.
- "Keep it awake for two hours" or "until 23:30": `lasttrack hold for 2h` or `hold until 23:30`. Say it is on and that `hold off` stops it. If the Mac will sit in a bag lid closed, ask whether they also want `awake on`.
- "Shut the Mac down (or put it to sleep) when everything is done", explicitly asked: `lasttrack shutdown arm --action shutdown` (or `sleep`), then confirm with `lasttrack status --json` that `shutdown.endAction` is what was asked and `shutdown.state` is `armed` or `waitingForAgent`. Tell the user what will happen and how to cancel. After arming for the user, do nothing more; do not disarm on your own.

## References

- `references/status-json.md`: read when parsing `status`, `agents` or `doctor` JSON, or what a failed command printed.
- `references/settings.md`: read when changing or reading a setting with `lasttrack config` (keys, ranges, defaults).
- `references/dry-run.md`: read only when the user asks to test a switch without real effect.
