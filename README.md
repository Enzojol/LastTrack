<p align="center">
  <img src="docs/images/banner.png" alt="Last Track: on an indigo background, the app icon, three rising bars with the last one orange, the wordmark and one sentence about what the app does, beside a frosted-glass card showing three agents at work and a Shutdown badge" width="830">
</p>

# Last Track

[README in French](README.fr.md)

**A macOS menu-bar app that shows which coding agents are working right now (Claude Code, Codex and other agent tools), keeps the Mac awake while they do, and can shut it down or put it to sleep once the last one is done.**

This is version 0.2.0: early, with one maintainer. Each release carries a prebuilt app for Apple silicon; it is ad hoc signed and not notarized, so macOS blocks its first launch (see "Why does macOS say the app cannot be opened?" below). Installing from source avoids that, and also sets up the login item, the `lasttrack` command and the skill. It is developed and tested on macOS 26 on Apple silicon only.

It can end the day for your Mac. Once armed, it shuts the Mac down or puts it to sleep after the last agent finishes, behind a countdown. To stop it, click Cancel in the countdown panel, or run `lasttrack shutdown disarm`.

<p align="center">
  <img src="docs/images/popover-dark.png" alt="The popover in Dark mode, on the system's Liquid Glass: a header with the number of agents at work, badges for Lid closed and Shutdown, working sessions as plain rows with a green dot and their subagents and times below, a waiting session with orange pause bars, and two switches below, the first with a Shut Down or Sleep picker" width="320">
  <img src="docs/images/popover-light.png" alt="The same popover in Light mode" width="320">
</p>

## What it does

**See who is working.** The menu-bar icon shows how many agents are working. The popover lists only the working sessions, each with the subagents and workflow agents running under it, the background commands it started, and how long each has been going. Sessions that are waiting for an answer from you are listed after them with orange pause bars. Codex sessions are read from Codex's own files, and other agent tools (Aider, Amp, Crush, Cursor Agent, Gemini CLI, GitHub Copilot CLI, Goose, opencode, Qwen Code and the names you add) are watched by their process. Clicking a row brings the terminal or editor that runs it to the front.

**Keep the Mac awake.** While agents work, and for 60 seconds after, the app stops macOS from going to idle sleep. This needs no permission and is on by default. A second switch keeps the Mac running with the lid closed, either only while agents work or until you switch it off. It lets go on its own when the battery is under its floor (15 % by default, 5 to 95 %), when the Mac runs hot, or after 12 hours in a row (1 to 72, or no limit). With no agent at all, "Keep Awake" in the panel menu holds the Mac awake for 1, 2, 4 or 8 hours, until a time, or until you stop it; it shows as a badge with the time left, counts as work for every hold and for an armed end action, and is forgotten when the app restarts. Two options are off or on as you like: keep the display on while agents work (off), and lock the screen when the lid closes during the lid-closed hold, with no external display (on).

**Close up after the last one.** A third switch shuts the Mac down once every agent has finished. It is never armed at launch. After the last agent has been idle for a grace period (2 minutes by default), a panel with a sound and a large cancel button counts down 60 seconds, then macOS is asked to shut down in the normal way so apps can offer to save. The app never forces a shutdown, and without the Automation permission the Mac goes to sleep instead. A selector next to the switch makes it put the Mac to sleep from the start: same grace, same countdown, no Automation dialog. Either way it fires once and the switch is off afterwards.

**Tell you when it matters.** Once you turn notifications on in Settings, the app can tell you when every agent is done, when a session has been waiting for you for 30 seconds, when the lid-closed hold lets go, and when a guard stops the countdown. Each one has its own switch; a notification names the project folder, never the conversation, and even that can be hidden. Every setting is in the Settings window, a standard grouped form, and in `lasttrack config`.

<p align="center">
  <img src="docs/images/manual-hold.png" alt="The popover with nobody at work: a Keep awake 1 h 59 badge under the header, a short invitation to start a coding agent, the two switches off, and a line at the bottom saying idle sleep is prevented, kept awake by hand" width="280">
</p>

<p align="center">
  <img src="docs/images/settings.png" alt="The Settings window, first part of the form: the end action and the wait before the countdown, then sleep and power" width="280">
  <img src="docs/images/settings-notifications.png" alt="The Settings window, second part: notifications and their switches" width="280">
  <img src="docs/images/settings-more.png" alt="The Settings window, last part: agents (other commands and other Claude Code folders), countdown sound and language" width="280">
</p>

A command-line client, `lasttrack`, and a Claude Code skill let an agent read the same state and flip the same switches.

## The look

The app looks like any other Mac app. On macOS 26 the popover sits on the system's Liquid Glass, in SF Pro with SF Symbols, system switches and a segmented Shut Down or Sleep picker. Working agents are plain rows with a green dot and waiting ones show orange pause bars; orange means caution (armed, countdown, waiting, warnings). Before macOS 26 the same layout uses the system's materials. Nothing moves while nobody works, and motion follows Reduce Motion.

<p align="center">
  <img src="docs/images/popover-motion.gif" alt="Two seconds of the popover while agents work: the activity bars in the header move and the times tick over" width="320">
  <img src="docs/images/countdown.png" alt="The countdown alert, a dark glass panel: Shutting down, 43 in a large numeral, a thin orange bar draining beneath it, and a full-width orange Cancel button" width="300">
  <img src="docs/images/countdown-sleep.png" alt="The same alert worded for the sleep end action: Going to sleep, 43, Cancel" width="300">
</p>

The icon, the wordmark, the colours and how to redraw them are in [docs/brand](docs/brand/README.md). The images on this page are rendered by the app itself from sample data (`scripts/make-screenshots.sh`).

No hook is needed. The app reads the files Claude Code already writes under `~/.claude`, the files Codex writes under `~/.codex`, and the process table.

## Requirements

- macOS 14 (Sonoma) or later to run it. It is developed and tested on macOS 26; it has not yet been run on macOS 14 or 15, so reports from those systems are welcome.
- Apple silicon. Intel is untested; a source build targets the architecture of the Mac that builds it.
- To build it: Xcode 26 or 27 (both built and tested in CI; macOS 26 SDK or newer, developed with Swift 6.3). The Command Line Tools for Xcode 26 or 27 are enough for the app alone: it then gets the classic icon instead of the layered Liquid Glass one, and the tests cannot be run, because they need the full Xcode. Xcode 26 does not install on macOS 14, so a Mac on macOS 14 can run a build made elsewhere but cannot make one.
- Claude Code, Codex or another agent tool. The formats of Claude Code's and Codex's files are not documented by their makers, so the tested versions are pinned in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## Install from source

```sh
git clone https://github.com/Enzojol/LastTrack.git lasttrack
cd lasttrack
scripts/install.sh
~/.local/bin/lasttrack doctor
```

`scripts/install.sh` builds a release bundle if there is none (`--rebuild` forces a new build) and never uses `sudo`. It:

- copies the bundle to `~/Applications/Last Track.app`, ad hoc signed;
- writes `~/Library/LaunchAgents/dev.lasttrack.app.plist`, which starts the app at login, restarts it after a crash but not after you quit it, and loads it, so the app starts now;
- links `~/.local/bin/lasttrack` to the command-line client (add `~/.local/bin` to your `PATH` if it is not there);
- links `~/.claude/skills/lasttrack` to `skill/lasttrack` in the clone, so keep the clone where it is.

To build without installing, run `scripts/build-app.sh`, which produces `build/Last Track.app`. To remove everything, run `scripts/uninstall.sh` (see [SECURITY.md](SECURITY.md#removing-everything)). The "Open at Login" switch in the panel menu points at the copy that is running, and is refused for a copy that cannot stay in place (a build folder, a disk image, a download not yet moved to Applications).

The same steps are available through `make`, which only wraps the scripts (`make help` lists every target):

```sh
make install                  # scripts/install.sh (pass flags with ARGS=--rebuild)
make app                      # scripts/build-app.sh: build/Last Track.app, ad hoc signed
make uninstall ARGS=--purge   # scripts/uninstall.sh with its flags
```

### Updating

Run `git pull` in the clone, then `scripts/install.sh --rebuild`. Your settings, the login item and the command-line link are kept. The app has no update check, so watch the repository's releases.

## First run

The app starts disarmed, with nothing to configure. Click the icon in the menu bar to open the popover.

Three things can ask for your attention, each at most once:

1. **The administrator prompt.** The lid-closed switch needs root. When you first turn the lid-closed switch on, the line under it asks for authorization. Tap it and macOS shows one standard administrator dialog. When you accept, the app installs exactly two files, after checking each one (`visudo -cf` for the first, `plutil -lint` for the second):

   | File | Mode and owner | What it is |
   |---|---|---|
   | `/etc/sudoers.d/lasttrack` | `0440`, `root:wheel` | One line that lets your user run two exact commands without a password |
   | `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` | `0644`, `root:wheel` | A boot-time safety net that undoes a stuck lid-closed hold; run once at boot, never kept alive, not loaded until the next boot |

   The sudoers line, with your user name in front:

   ```
   <your user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
   ```

   Nothing else is installed, and nothing else runs as root. [SECURITY.md](SECURITY.md) explains each command and what the rule means for your Mac. Without the rule, everything still works except the lid-closed switch.

2. **The Automation dialog.** The first time you arm the shutdown switch, macOS asks whether Last Track may control the login window. That is how the app sends the normal, save-friendly shutdown request. It is asked when you arm, while you are at the Mac, never at shutdown time. If you refuse, or the permission is not known, the Mac goes to sleep instead of shutting down, and until it is granted the armed reminder, the countdown and the `lasttrack` replies all say sleep. With the end action set to sleep there is no Automation dialog: sleep needs no permission.

3. **The notifications permission.** Notifications are off until you turn them on in Settings; that click is the only time macOS asks. A quiet line in the panel offers it until you do or dismiss it.

`lasttrack doctor` reports the state of all three.

## Language

The app and the client speak English and French. The first of these that names one of them wins:

1. `LASTTRACK_LANGUAGE=en` or `fr` in the environment, for one command or one launch;
2. `defaults write dev.lasttrack.app language fr` (or `en`), shared by the app and the client; `defaults delete dev.lasttrack.app language` goes back to the system choice;
3. your preferred languages: the app's own language if you set one for it in System Settings, otherwise the order of your system languages;
4. English.

The language chosen in the Settings window applies at once; a `defaults write` applies at the next launch. Output for scripts never changes with the language: `--json` is always the same, and JSON keys, state codes, exit codes and the log stay in English.

## How it finds agents

Every 2 seconds the app scans, read-only:

- `~/.claude/sessions/<pid>.json`: one file per live Claude Code process, giving its state (busy, idle, waiting), when that state began and the session id. A file whose process is gone, or whose pid now belongs to another program, is ignored.
- `~/.claude/projects/*/<sessionId>.jsonl`: the session transcript, read incrementally for its title lines only, to show a readable name.
- `<sessionId>/subagents/` next to the transcript: the metadata of Agent-tool subagents, and the folders of workflow runs with their journals, to tell which are still running.
- The process table of your own user: pids, parents and CPU time, plus the command line of processes that sit under a live Claude Code session, only to recognise the shell snapshots of its background commands.
- `CLAUDE_CONFIG_DIR` in the app's environment and in that of each Claude Code process (that variable only; also when it runs through `node` or another script host), to find sessions kept in another folder, plus the folders you add in Settings; up to 8 folders in all.
- `~/.codex/sessions/**/rollout-*.jsonl`, also under the `CODEX_HOME` of the app's environment and of each running Codex process (that variable only), only while a Codex process is running and holds the file open: read incrementally for the start and end of each turn, the session id and its folder. A session with an open turn is working until neither its file has grown nor its process has used CPU for 30 minutes.
- For other agent tools, the process name (or the script a `node`, `bun` or `python` process runs): such a row works while its process tree uses CPU, and goes idle after 10 quiet minutes.

Only the tools listed in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md), running as processes of your own account on this Mac, are seen. An agent in a container, a virtual machine or over SSH, or a tool not on that list, is invisible, so an armed end action does not wait for it. Add its command name to the "Other agent commands" setting (`customAgentNames`), or hold the Mac awake by hand with "Keep Awake" or `lasttrack hold`.

It never reads `*.key` or `.credentials.json`, and it never stores or logs message contents. Some of the files it opens are JSON lines that contain message text; the text is parsed past and discarded at once, and only titles, ids, states and timestamps are kept, in memory. It does not install hooks or change Claude Code's settings. [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) lists every file and field, and what happens when a format changes: a live session whose state cannot be told is never counted as an agent, and it also holds the shutdown off.

## Safety model

The short version. [SECURITY.md](SECURITY.md) has the full threat model.

- **Never armed at launch.** The shutdown switch lives in memory only. A login, a crash restart or a reboot always starts it disarmed, so a boot can never lead to a shutdown.
- **Arming waits for work.** The countdown starts only after agents have been seen working since you armed, followed by a full grace period with no work. If the Mac slept in the meantime, the grace period or countdown starts over, so you never open the lid onto three seconds.
- **Anything unclear holds the shutdown.** A live session in an unknown state or an unknown file format, a suspended session, an idle background command, or a scan that failed all keep the shutdown from starting.
- **The shutdown is never forced.** The app sends the system's own shut-down request, so apps get the chance to ask to save. If one refuses because of unsaved work, a detached helper puts the Mac to sleep 90 seconds later, provided nobody touched the keyboard or mouse. When the request cannot be sent (the Automation permission is not granted, refused or unknown, or the send fails), the Mac is put to sleep instead.
- **The Mac is never left unable to sleep.** The app only resets a lid-closed hold that it set itself, and gives it back when you quit, on SIGTERM, SIGINT and SIGHUP, through a watchdog that notices a crash within about 5 seconds and a frozen app after 3 minutes, at the next launch, before every shutdown and at the next boot through the boot-reset daemon.
- **Guards.** The lid-closed hold is released on battery under the floor (15 % by default, 5 to 95 %; taken again 5 points higher or on AC), when the thermal state is serious or critical, and after 12 hours in a row (configurable, 1 to 72 hours or no limit). If the battery cannot be read, it is released. A scan of the agents that does not answer within 10 seconds no longer stops these guards; its last picture is kept for 10 minutes at most.
- **Stuck sessions stop counting.** A session that has said busy for 30 minutes while nothing moved (no CPU in the processes it started, no transcript growth) becomes uncertain: it no longer keeps the Mac awake, and it still holds the end action off.
- **Locked when the lid closes.** When the lid closes while the lid-closed hold runs and no external display is connected, the screen is locked (on by default).
- **One copy only.** An exclusive lock keeps a second launch from touching anything.
- **Local only.** The control socket is a Unix socket in a folder only you can open. The app makes no network connection of any kind.

## The command line

```
lasttrack status [--json]                     app state, switches, power readings, working agents
lasttrack agents [--json]                     working agents and waiting sessions only
lasttrack awake on|off [--always]             lid-closed switch (--always: not only while agents work)
lasttrack awake idle on|off                   idle-sleep prevention while agents work (on by default)
lasttrack shutdown arm [--grace <s>] [--action shutdown|sleep] | disarm | cancel
lasttrack hold on|off | for <duration> | until <HH:MM>   keep the Mac awake with no agent (30m, 2h, 1h30m)
lasttrack config list|get <key>|set <key> <value>        the settings, as in the Settings window
lasttrack wait [--timeout <s>]                exit 0 once no work is present
lasttrack doctor [--json]                     sudoers rule, Apple-event permission, notifications, Claude folders, login item, versions
```

```sh
lasttrack status                      # one screen: switches, power, who is working
lasttrack agents --json | jq '.agentCount'
lasttrack awake on                    # keep the Mac awake lid closed, while agents work
lasttrack awake on --always           # ... or until you run: lasttrack awake off
lasttrack awake idle off              # allow idle sleep again while agents work
lasttrack shutdown arm --grace 300    # 5 minutes after the last agent finishes, the saved action (shutdown unless changed)
lasttrack shutdown arm --action sleep # arm, and sleep rather than shut down (the choice sticks)
lasttrack shutdown disarm             # change your mind
lasttrack hold for 2h                 # keep the Mac awake for two hours (24 h at most), agents or not
lasttrack hold until 23:30            # ... or until a time (`hold off` ends it)
lasttrack config set grace 600        # change a setting, effective on the next tick; `config list` shows them all
lasttrack config set lidHoldCapHours 0   # no time limit on the lid-closed hold
lasttrack wait --timeout 3600         # block until nothing is working (exit 1 on timeout)
lasttrack doctor                      # what is installed and what is missing
```

`lasttrack --help` prints the full usage, including how to choose the language. `status`, `agents` and `wait` work without the app: the client scans by itself and reports that the app is not running. `config list` and `config get` read the settings file when it is not running. Commands that change a switch or a setting need the app, and start it from `~/Applications` or `/Applications` if it is not running.

Exit codes: `0` ok, `1` app unreachable (or `wait` timed out), `2` usage, `3` refused (for example `awake on` without the sudoers rule), `4` a switch command timed out and may have been applied. On failure stdout stays empty and the reason goes to stderr.

With `--json` the output is one stable line (`"schema": 1`). The shapes of `status`, `agents` and `doctor` are documented in [skill/lasttrack/references/status-json.md](skill/lasttrack/references/status-json.md). `status --json` also carries `manualHold`, `lidAwake` (with its time limit) and `shutdown.endAction` and `shutdown.willSleep` (true when the Mac will really go to sleep, for example a shutdown without the Automation permission); `tool` is `claudeCode`, `codex` or `other`. For example, `agents --json` looks like this (with a subagent, `children` holds an entry for it):

```json
{"agentCount": 1, "app": "running", "generatedAt": "2026-12-06T10:00:00Z", "schema": 1,
 "sessions": [{"id": "...", "pid": 4242, "name": "my-project", "status": "busy", "tool": "claudeCode",
               "source": "sessionFile", "profile": ".claude",
               "since": "2026-12-06T09:40:00Z", "elapsedSeconds": 1200, "cwd": "/path/to/project",
               "backgroundShells": 0, "activeShells": 0, "idleShells": 0, "suspended": false,
               "children": []}],
 "waiting": []}
```

Every count includes the session that runs the command. From inside a busy Claude Code session, `lasttrack wait` therefore does not return while that session works; the skill explains the workaround. `wait` watches agents only: a manual hold does not keep it waiting.

### Trying a switch without touching your Mac

Never test switching against the installed app. The app and the client both take `--dry-run` (or `LASTTRACK_DRY_RUN=1`): every system action is written to a log instead of being done, and the instance has its own socket, settings and log. [CONTRIBUTING.md](CONTRIBUTING.md#dry-run-rules) has the recipe.

## Using it from an agent

`scripts/install.sh` links the skill into `~/.claude/skills/lasttrack`. Once it is there, you can ask Claude Code things like "what is running right now?", "keep the Mac awake lid closed while this runs", or "shut the Mac down when everything is finished", and it will use the client. The skill sets two rules for the agent: arm the shutdown only when you explicitly asked for it, and never change a switch you did not mention. The full text is in [skill/lasttrack/SKILL.md](skill/lasttrack/SKILL.md).

Claude.ai and the web app are not supported: the skill drives a local Mac app. Other agents can use the plain `lasttrack` CLI.

**Agent guard.** The plugin and the skill carry a Claude Code hook, `skill/lasttrack/scripts/guard-arm.sh`, that reads every Bash command before it runs. When a command would arm the end action (`lasttrack shutdown arm` with any flags, by any path, behind `sudo`, `env`, `time`, `stdbuf`, `script`, `unbuffer`, `watch`, `find -exec`, `nohup sh -c '…'`, `bash -eo pipefail -c '…'`, `$(…)` and the like) or change it (`lasttrack config set endAction …`), Claude Code stops and asks you to confirm, with the reason. Three kinds of command pass without a question: the other `lasttrack` commands, text that only mentions one (in `grep` or a commit message), and a command with `--dry-run` or with `LASTTRACK_DRY_RUN=1` in its environment. The last assignment of `LASTTRACK_DRY_RUN` before the command is the one that counts, and `env -u LASTTRACK_DRY_RUN`, `env -i`, `exec -c`, `sudo` and `doas` undo it, so `LASTTRACK_DRY_RUN=1 sudo lasttrack shutdown arm` is still asked. The cases are in `scripts/test-guard-arm.sh`, and they are what the guard is held to; nothing else is promised.

Limits. It reads the text of one Bash command, nothing more. A script written to a file and then run is not read; neither is another interpreter (`python -c`, `perl -e`, `osascript` with `do shell script`), a shell function or alias defined in the same command, a name that never spells `lasttrack` (`${l}track`, a copy or symlink under another name), a wrapper not listed above, or a request sent straight to the app's control socket. A variable is read as the value that the same command gives it, and a value it cannot know gets the question only when the command spells `arm` or `endAction`. A shell that reads its commands from a pipe gets the question whenever the command mentions lasttrack. Only Claude Code runs hooks, and only for its Bash tool: other agents, other tools and the CLI typed by hand are not guarded.

When it starts. The plugin runs the hook from the start of each session (`hooks/hooks.json`). A skill linked by `scripts/install.sh` runs it from its own header, which Claude Code reads only when the skill is first used in a session: until then the hook is not there. To guard from the first command with a linked skill, add a user-level hook that points at the script, in `~/.claude/settings.json` (this is a snippet to merge by hand; nothing installs it):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "\"$HOME/.claude/skills/lasttrack/scripts/guard-arm.sh\"" }
        ]
      }
    ]
  }
}
```

With that hook, and with the skill used or the plugin installed, a command is read by the guard more than once; each reading gives the same answer.

The repository is also a Claude Code plugin marketplace (`.claude-plugin/`), so the skill can be installed without cloning it: `/plugin marketplace add Enzojol/LastTrack`, then `/plugin install lasttrack@lasttrack`. The plugin carries the skill and its guard hook (`hooks/hooks.json`, active from the start of each session); the app and the `lasttrack` client still come from `scripts/install.sh`.

## FAQ

**Is the sudoers rule safe?**
It allows two exact commands and nothing else: `pmset -a disablesleep 0` and `pmset -a disablesleep 1`. sudo matches the argument list exactly, so any other `pmset` call still asks for a password. The honest cost: any program already running as you can use those two commands without a password, so it can keep your Mac awake in a bag. It cannot run anything else as root. If you do not want that, skip the administrator prompt; everything except the lid-closed switch keeps working. Details in [SECURITY.md](SECURITY.md).

**What if the app crashes while the Mac is held awake?**
A small detached watchdog notices that the app's process is gone and resets the setting within about 5 seconds. If that fails too, for example after a power cut, the boot-reset daemon resets it at the next boot, but only when Last Track's own ownership flag is present, so a setting made by someone else is never touched. Last Track assumes the setting can outlive a reboot, which is why it also resets before every shutdown. If the sudoers rule is removed while the app holds the Mac awake, the app cannot reset the setting by itself; the lid-closed row says so and offers a button that runs one administrator dialog to reset it.

**Does it work on battery?**
Yes. Idle-sleep prevention works on battery above the floor. The lid-closed hold works on battery too, and lets go under the floor, 15 % by default (it takes hold again 5 points higher or on AC), or when the Mac gets hot. A closed MacBook in a bag gets warm and drains its battery; use the lid-closed switch on purpose. The floor, from 5 to 95 %, can be changed in Settings or with `lasttrack config set batteryFloor <percent>`.

**Why does macOS say the app cannot be opened?**
Because it is not notarized. A copy you build yourself with `scripts/install.sh` is not quarantined, so macOS lets it run. The prebuilt copy from a release, downloaded in a browser, is quarantined and only ad hoc signed: the first launch is blocked, and you must open System Settings > Privacy & Security, scroll to the Security section, choose "Open Anyway" (it is offered for about an hour after the blocked attempt) and enter your password. Control-click > Open no longer works for this since macOS 15. Notarized releases are on the roadmap.

**How do I check a downloaded release?**
Each release carries `SHA256SUMS` and a signed build provenance attestation for the zip. In the folder with both files:

```sh
shasum -a 256 -c SHA256SUMS
gh attestation verify LastTrack-<version>.zip --repo Enzojol/LastTrack
```

The first line compares the zip with the checksum, the second checks that this repository's release workflow built it.

**Which agents are supported?**
Claude Code (sessions, subagents, workflow agents and background commands, in `~/.claude` and in other folders set with `CLAUDE_CONFIG_DIR`) and Codex sessions (in `~/.codex` and in `CODEX_HOME` folders), read from their files, on the versions listed in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). Aider, Amp, Crush, Cursor Agent, Gemini CLI, GitHub Copilot CLI, Goose, opencode, Qwen Code and the names you add in Settings are seen by their process only: the app knows they run and use CPU, not what they are doing. Codex's own subagents are not listed yet.

**Why did the lid-closed hold stop by itself?**
It lets go for one of three reasons, shown on its row and, if you turned notifications on, announced: the battery went under the floor, the Mac got hot, or the time limit ran out (12 hours in a row by default; `lasttrack config set lidHoldCapHours 0` removes it). The switch stays on after a limit, and turning it off and on again starts a new count.

**Are notifications sent for real?**
Only after you turn them on in Settings. macOS may refuse them for a build with no Developer ID; the Settings window then says so. `lasttrack doctor` reports the state.

**Why is my session missing from the list?**
Check `lasttrack doctor`: it lists the Claude Code folders the app looks in. A session started with another `CLAUDE_CONFIG_DIR` is found through its process, unless that folder is outside your home folder or in a place macOS guards (Documents, Desktop, Downloads, iCloud Drive): doctor then names it, and adding it in Settings makes the app read it; a folder that no running process names can be added in Settings (or `lasttrack config set extraClaudeRoots ~/.claude-work`). A session that said busy for 30 minutes while nothing moved is shown as uncertain and leaves the list.

**Does it send anything anywhere?**
No. Nothing leaves the Mac: no telemetry, no update check, no network connection. The only socket is a local Unix socket for the command-line client. You can check: `grep -rnE 'URLSession|import Network|AF_INET' Sources` finds nothing. The app starts local processes only (`sudo`, `pmset`, `osascript`, `/bin/sh`, `ioreg` and `open`, each by absolute path).

## Known limits

- Not notarized: macOS blocks the first launch of a downloaded copy (see "Why does macOS say the app cannot be opened?").
- No Intel build, and only Apple silicon is tested. macOS 14 and 15 are untested.
- One account per Mac for the lid-closed permission: the rule file is shared by all accounts, and the last account to install it owns it.
- Open at Login needs the app on an internal disk: a copy on a disk image, an external disk or a read-only volume is refused.
- An agent watched only by its process counts as done after 10 quiet minutes.
- Agents in containers, virtual machines, over SSH, or outside the list in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) are not seen (see "How it finds agents").
- VoiceOver and keyboard-only use have not yet been tested by hand.

## How it compares

A short, factual map as of December 2026. It comes from each project's README and, for most of them, a read of its source (nothing was built or run). The field moves quickly, so check before relying on it, and please open an issue if something here is out of date. Every project below is good at something Last Track is not.

| Project | What it does that Last Track does not | What Last Track does that it does not |
|---|---|---|
| [Adrafinil](https://github.com/kageroumado/adrafinil) | Hooks for about eleven agents, so it knows each turn exactly; a privileged helper with a thermal cut-out; an MCP server; a menu to hold for 15 minutes to a day; a recap when you open the lid; Homebrew and an updater | Hook-free reading with rows for subagents, workflow agents and background commands; a shutdown or sleep once everyone is done, behind a countdown; no network at all |
| [Keepwatch](https://github.com/AgentSkillDeck/keepwatch) | Agents found by process scan, a URL scheme, a signed build, and Linux and Windows betas; a lid-closed session with its own limits | Reads Claude Code's and Codex's own state instead of guessing from CPU; an end action; a boot-time reset of the lid-closed setting |
| [Agent Session Pilot](https://github.com/CharlonTank/agents-sleep-preventer) | Claude Code, Codex and Hermes through hooks; click to focus a terminal; bedtime sleep; a Telegram bridge; notarized releases, Homebrew, Linux and Windows builds | No hook and no network; subagents and workflow agents as rows; a countdown with a cancel key; a shutdown as well as sleep |
| [Crema](https://github.com/karanb192/crema) | Reads the same status file, plus the process environment for Claude folders; manual holds from 30 minutes to 8 hours, a switch for the display, an awake ledger; a notarized build and a Homebrew cask | A lid-closed mode, an end action, notifications, a command-line client with `doctor`, Codex rollout files and subagent rows (its README lists none of these) |
| [thumbs-out](https://github.com/mj0lken/thumbs-out) | A catalog of about twenty agents by process, time-kept-awake statistics, a lid-closed mode, a Homebrew cask | Folders set with `CLAUDE_CONFIG_DIR`, subagent rows, notifications, an end action, a command-line client |
| [cc-vigil](https://github.com/yasyf/cc-vigil) | Shortcuts actions, a transcript-based view of pending work, a notarized build and a Homebrew cask (under a non-commercial licence) | No hooks to install, Codex and other agents, an end action |
| [Sleep Switch](https://github.com/mistermantas/macos-sleep-switch) | A process scan for about fifteen agents, sleep after the last one, a shutdown in its direct-download build, fan control, an iOS companion | A visible countdown with a cancel key, subagent rows, a command-line client with `doctor` and `wait`, and a reading of agent state from files |
| Notch and status-bar monitors, such as [coucou](https://github.com/Louis-CFM/coucou) and [agent-hud-open](https://github.com/jazzenchen/agent-hud-open) | Show agents and their state at a glance, answer permission prompts from the list, much larger audiences | Keep the Mac awake and end the day for you; they are monitors |
| Claude Code itself | `claude agents` lists background sessions in the terminal (a research preview); Claude Code keeps the Mac from idle sleep while it works | A lid-closed hold, an end action, and a list across Claude Code, Codex and other tools |
| Amphetamine, KeepingYouAwake, Caffeine, `caffeinate` | General keep-awake with triggers and long histories | Knowledge of agents |

Where Last Track stands: it reads agent state from files and processes with no hook and no network, writes nothing to any agent's files, lists subagents, workflow agents and background commands as rows, treats anything it cannot read as a reason not to shut down, and ends the day with a cancellable countdown, as a shutdown or a sleep. Several of the tools above also put the Mac to sleep when work ends; as far as those sources show, only [Sleep Switch](https://github.com/mistermantas/macos-sleep-switch) also offers a shutdown (after a confirmation dialog and a short idle check, in its direct-download build), and none of them shows a countdown. What it lacks: a signed and notarized build, Homebrew, an Intel build, an MCP server, a URL scheme, a hotkey, hooks for exact state in more agents, and Linux or Windows versions.

## Roadmap

In the order the comparison above suggests users will care. These are directions, not promises; open a feature request to weigh in.

1. Signed and notarized builds, with a Homebrew cask, so a download opens without the Gatekeeper detour.
2. An Intel (universal) build, and tests on macOS 14 and 15.
3. A URL scheme and Shortcuts actions, then an MCP server, so other tools can drive the switches.
4. A global hotkey for the manual hold and the end action.
5. More precise state for more agents, starting with Codex's subagents, and a check against `claude agents`.
6. More end actions (lock, display sleep, a command hook) and a command or webhook run on events.
7. An awake ledger: what held the Mac awake, for how long, and a recap when you come back.
8. More languages: the string table is built for it (see [CONTRIBUTING.md](CONTRIBUTING.md#adding-a-language)).

## Documentation

- [SECURITY.md](SECURITY.md): threat model and how to report a vulnerability.
- [docs/SAFETY.md](docs/SAFETY.md): each safety property, the test that holds it and the CI job that runs it.
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): measured scan time, idle CPU and memory, with the machine and the date.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): modules, the tick, the policy, the safety chain.
- [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md): which Claude Code and Codex files and fields are read, and the process names watched.
- [docs/TESTING.md](docs/TESTING.md): the manual checks that need your password, your lid or a real shutdown.
- [docs/brand](docs/brand/README.md): the icon, the wordmark, colours and how to redraw them.
- [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).

## Independence

Last Track is an independent open-source project. It is not affiliated with, endorsed by or sponsored by Anthropic or any other agent vendor. Claude, Claude Code, Codex and the other tools named here are trademarks of their respective owners and are named here only to say which software the app works with.

## Licence

[MIT](LICENSE), for the code and the artwork (icon, wordmark, banner). The app bundles no fonts. The wordmark is outlined from Inter, which is under the SIL Open Font License 1.1; its licence text is in [Assets/fonts/Inter](Assets/fonts/Inter).
