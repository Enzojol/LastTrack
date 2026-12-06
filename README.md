# AgentWake

A menu-bar app for one Mac (macOS 26) that answers three questions about the Claude Code agents running on it:

1. **Who is working right now, and for how long?** The menu-bar icon shows the number of working agents. The popover lists only working sessions, each with its running subagents and workflow agents underneath, and the sessions waiting for an answer.
2. **"Éteindre le Mac quand tout est fini"**: shut the Mac down once every agent has finished.
3. **"Rester éveillé capot fermé"**: keep the Mac running with the lid closed while agents work (or always, if you choose).

Besides the two switches, AgentWake keeps the Mac from going to idle sleep whenever agents are working, lid open or closed, because Claude Code's own `caffeinate` does not cover a session that only waits on background agents. This needs no permission and is on by default (see "Idle sleep while agents work" below).

A command-line tool, `agentwake`, and a skill let Claude Code read the same state and flip the same switches.

No hook is needed. AgentWake reads the files Claude Code already writes under `~/.claude` (session files, transcript titles, subagent metadata and workflow journals). It never reads `*.key` or `.credentials.json` and never stores or logs message contents.

## Install

```sh
scripts/install.sh            # builds build/AgentWake.app if missing, installs it and starts it
scripts/install.sh --rebuild  # rebuild first
```

No `sudo`. The script:

- copies the bundle to `~/Applications/AgentWake.app` (ad hoc signed, built locally, so Gatekeeper does not get involved);
- writes `~/Library/LaunchAgents/com.agentwake.app.plist` (starts at login, restarted after a crash but not after you quit it, Aqua sessions only) and loads it, which starts the app now;
- links the CLI: `~/.local/bin/agentwake` points to `~/Applications/AgentWake.app/Contents/MacOS/agentwake` (add `~/.local/bin` to your `PATH` if it is not there);
- links the skill: `~/.claude/skills/agentwake` points to `skill/agentwake` in this repo, so the repo must stay where it is.

`scripts/uninstall.sh` reverses all of it (see below). The footer menu's "Lancer au démarrage" writes or removes the same LaunchAgent file. It takes effect at the next login. The app never runs `launchctl` itself.

To build without installing: `scripts/build-app.sh` produces `build/AgentWake.app`.

## The one administrator prompt

Lid-closed mode and the last-resort shutdown need root. AgentWake asks once. Turn "Rester éveillé capot fermé" on, and the line under it reads "autorisation requise". Tap it, and macOS shows one standard administrator dialog. When you accept, the app installs the rule file `/etc/sudoers.d/agentwake`, mode `0440`, owner `root:wheel`, after checking it with `visudo -cf`:

```
<your user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /sbin/shutdown -h now
```

This rule allows exactly three commands, with exactly these arguments, and nothing else, without a password:

| Command | Used for |
|---|---|
| `/usr/bin/pmset -a disablesleep 1` | keep the Mac awake with the lid closed |
| `/usr/bin/pmset -a disablesleep 0` | give that back |
| `/sbin/shutdown -h now` | the forced shutdown, only when the graceful request could not be sent at all (Automation consent missing or refused) |

sudo matches the argument list exactly, so any other `pmset` or `shutdown` invocation still asks for your password. Your user name is checked against `^[a-z_][a-z0-9_-]*$` before it goes into the rule. The app checks whether the rule is present with `sudo -n -l /usr/bin/pmset -a disablesleep 1`, at most once a minute, and that check changes nothing. The same dialog also installs `/Library/LaunchDaemons/com.agentwake.boot-reset.plist` (mode `0644`, owner `root:wheel`, run once at boot, never kept alive). At boot it looks for AgentWake's ownership flags in `~/Library/Application Support/AgentWake` (`sleep-disabled-owned.*`); only if one is there, meaning a crash or a power cut left AgentWake's SleepDisabled = 1 behind, it runs `pmset -a disablesleep 0` and removes the flags. Without a flag it does nothing, so a SleepDisabled set by someone else is never touched. It is not loaded at install time; launchd picks it up at the next boot. `agentwake doctor` says whether it is installed. `scripts/uninstall.sh` removes the rule and the daemon through the same kind of dialog, unless you pass `--keep-privilege`.

Without the rule, the lid switch stays on but shows "autorisation requise" and holds nothing. If the rule disappears while AgentWake holds the Mac awake, it cannot reset SleepDisabled on its own: the lid row then reads "Le Mac ne peut pas se mettre en veille (SleepDisabled=1)" whatever the switch says, with a "Remettre la veille" button (one administrator dialog that resets it) and a "réinstaller l’autorisation" choice. Nothing automatic ever opens that dialog; the app only retries the reset once a minute without a prompt. Shutdown-when-done still works: it asks loginwindow for a normal shutdown, and if that request cannot be sent it puts the Mac to sleep instead.

## The CLI

```
agentwake status [--json]                     app state, switches, power, working agents
agentwake agents [--json]                     working agents and waiting sessions only
agentwake awake on|off [--always]             lid-closed switch (--always: not only while agents work, until off)
agentwake awake idle on|off                   idle-sleep prevention while agents work (on by default)
agentwake shutdown arm [--grace <s>] | disarm | cancel
agentwake wait [--timeout <s>]                exits 0 once no work is present
agentwake doctor [--json]                     privilege rule, Apple-event permission, login item, versions
```

`status`, `agents` and `wait` work without the app: the CLI scans by itself and reports `app: notRunning`. Commands that change a switch need the app and start it from `~/Applications` if it is not running. Exit codes: `0` ok, `1` app unreachable (or `wait` timed out), `2` usage, `3` refused (for example `awake on` without the privilege rule), `4` a switch command timed out and may have been applied (the state read afterwards is printed, or "état inconnu"). On failure stdout stays empty and the reason goes to stderr, except `doctor` without `--json` when the app is unreachable: it prints a partial offline report (CLI and macOS versions) and exits 1; `doctor --json` then prints nothing on stdout. Every count includes the calling session, so from inside a Claude Code session `agentwake wait` (or polling until `agentCount` is 0) does not end while that session works: poll `agentwake agents --json` until no session other than `$CLAUDE_CODE_SESSION_ID` is listed, or run `wait` from a detached script. The JSON shapes are documented in `skill/agentwake/SKILL.md`.

For development, the app binary takes `--dry-run`, and so does the environment variable `AGENTWAKE_DRY_RUN=1`. With it, every system action (pmset writes, the idle assertion, the shutdown tiers, the LaunchAgent file, the sudoers install) is written to the log instead of being done, and the settings go to a separate `com.agentwake.app.dry-run` domain. A dry-run instance uses its own socket (`control-dry-run.sock`), its own flag and marker names and its own log (`~/Library/Logs/AgentWake/agentwake-dry-run.log`), so it runs next to the installed app without answering for it or touching its log. Its countdown panel plays no sound and says "simulation". Two environment variables are honoured in dry run only, and ignored (with a log line) in real mode:

- `AGENTWAKE_CLAUDE_ROOT`: the folder scanned instead of `~/.claude`;
- `AGENTWAKE_SUPPORT_DIR`: the folder that holds the socket, the flags, the log and the settings (a `settings.plist` there instead of any preferences domain).

Drive a dry-run instance with `agentwake --dry-run ...` (or `AGENTWAKE_DRY_RUN=1 agentwake ...`, with the same `AGENTWAKE_SUPPORT_DIR` if you set one). A dry-run CLI only talks to the dry-run socket, never starts the installed app, and exits 1 with "aucune instance dry-run lancée" when no dry-run instance answers. Its switching requests carry `"requireDryRun": true`, which a real instance refuses. A plain `agentwake` that gets an answer from a dry-run instance warns on stderr. `--render-preview <png>` draws the popover from sample data and exits.

## Idle sleep while agents work

Whenever work is present (a busy session, running subagents, an active background command, or a session waiting for an answer for less than 10 minutes) and for 60 s after it ends, the app holds a `PreventUserIdleSystemSleep` power assertion, so macOS does not go to idle sleep under a running workflow. It is released on battery under the battery floor (15 %, back at 20 % or on AC), when the battery cannot be read, and when the Mac is hot, like the lid switch. A background command that has used almost no CPU for 30 minutes (an idle `npm run dev`) under a session that is not busy does not count either: it is shown as "commande inactive (ignorée pour la veille)" and still holds off the shutdown. Sessions in an unknown state do not count, nor do suspended ones (stopped with ^Z or SIGSTOP): those are listed as "suspendue" and still hold off the shutdown, since you may resume them. It needs no permission and does not touch SleepDisabled: closing the lid still puts the Mac to sleep unless "Rester éveillé capot fermé" is on. While it is held, the popover footer, `agentwake status` and `agentwake doctor` say "veille automatique empêchée : agents au travail". Turn it off with the footer menu's "Empêcher la veille pendant le travail" or `agentwake awake idle off` (saved, `keepAwakeWhileWorking` in the settings).

## Safety rules

- **Never armed at launch.** The shutdown switch lives in memory only and is not saved. A login, a crash restart or a reboot always starts disarmed, so a boot can never lead to a shutdown.
- **Arming waits for work.** The countdown starts only after work has been seen since you armed it, followed by a full grace period with no work (default 2 min). Then a 60 s panel appears in the middle of the screen with a sound and a large "Annuler" button. Work coming back cancels the countdown and the switch stays armed. Annuler disarms it. If more than 10 s pass between two checks while the grace period or the countdown runs (the Mac slept), that phase starts over in full, so you never open the lid onto a countdown with a few seconds left. A live session whose state cannot be told (a session file format AgentWake does not know, an unknown status) or a scan that could not read the sessions also holds the countdown off, and `agentwake status` and `doctor` say so; such a session is not counted as an agent and never keeps the Mac awake.
- **The shutdown is graceful, and never forced over unsaved work.** SleepDisabled is reset to 0, then loginwindow gets the standard shutdown request, so apps can ask to save. Just before it, a small detached helper starts (`agentwake-shutdown-fallback` in `ps`); it does not die with the app. If the Mac is still up 90 s later (an app refused because of unsaved work) and nobody touched the keyboard or mouse meanwhile, the helper puts the Mac to sleep with `pmset sleepnow` and reopens AgentWake. It never forces a power-off. Only when the request cannot be sent at all (the Automation consent is missing or refused) does the app run `sudo -n /sbin/shutdown -h now` at once, or `pmset sleepnow` without the rule. While the helper waits, the panel, the popover and `agentwake status` show "veille dans N s si le Mac est encore allumé" with a cancel; any command (`agentwake shutdown cancel`, the switches), work coming back or a wake cancels it, and quitting the app does not.
- **The Mac is never left unable to sleep.** AgentWake only resets a SleepDisabled = 1 that it set itself (an ownership flag file in `~/Library/Application Support/AgentWake`), and gives it back:
  - when you quit, and on SIGTERM, SIGINT or SIGHUP;
  - through a watchdog: every time the app sets 1, a small detached shell (`agentwake-watchdog` in `ps`) waits for the app's pid to disappear (crash, `kill -9`) and then resets it within about 5 s. Each hold has its own flag file (`sleep-disabled-owned.<id>`) and its own watchdog, which only ever looks at that file, so an old watchdog cannot undo a newer hold;
  - at launch, when a previous run left a flag behind: its watchdog is stopped first, then the setting is reset;
  - while holding: if SleepDisabled reads 0 although the flag is still there (someone reset it), the app sets it again, at most every 30 s;
  - before every shutdown, because the setting survives a reboot;
  - when you uninstall.
- **Guards.** Lid-closed mode lets go when the Mac is on battery below 15 % or when the thermal state is serious or critical. The line under the switch says why ("coupé : batterie 12 %", "coupé : température"). It takes hold again only when the battery is back to 20 % or more (or on AC), or when the Mac has cooled to nominal or fair.
- **Only one copy runs.** Each instance takes an exclusive lock on `~/Library/Application Support/AgentWake/control.lock` (`control-dry-run.lock` in dry run) before it touches the control socket (`control.sock`, mode 0600, in a 0700 folder). A second launch finds the lock held and exits without touching anything. If the socket itself cannot be opened, the app keeps running and the popover says so.
- The log, `~/Library/Logs/AgentWake/agentwake.log` (`agentwake-dry-run.log` for a dry-run instance), gets one line per state change and every system action. It holds no session names and no transcript contents.

## Uninstall

```sh
scripts/uninstall.sh                   # everything, including the sudoers rule (one administrator dialog)
scripts/uninstall.sh --keep-privilege  # leave /etc/sudoers.d/agentwake
scripts/uninstall.sh --purge           # also delete the log and the settings
```

The script quits the app (which resets SleepDisabled if it owns it). It then runs the installed app once with `--uninstall-cleanup`, which resets anything still owned and removes the sudoers rule. Finally it removes the bundle, the LaunchAgent, the CLI link and the skill link. The script itself never calls sudo.

## Manual tests only you can run

Everything above was tested with fakes and in dry-run mode. These steps need your password, your lid or a real shutdown, so they are yours to run after installing. Keep `tail -f ~/Library/Logs/AgentWake/agentwake.log` open in a terminal while you do them.

1. **Privilege prompt.** Turn on "Rester éveillé capot fermé", then tap "autorisation requise". You should get exactly one administrator dialog, with the French text. Afterwards:
   - `ls -l /etc/sudoers.d/agentwake` shows `-r--r----- root wheel`;
   - `sudo -n -l /usr/bin/pmset -a disablesleep 1` exits 0 without asking for a password;
   - `agentwake doctor` says the rule is installed.

   Run it a second time and cancel the dialog: the switch should stay on "autorisation requise" and the log should say the prompt was cancelled. If the rule is installed but `sudo -n -l` still refuses, `/etc/sudoers` lacks `#includedir /private/etc/sudoers.d`.
2. **Lid closed, on AC.** With an agent working and the switch on, check that `pmset -g | grep -i sleepdisabled` shows 1 and the bar icon is the eye. Close the lid for a few minutes; the agent should keep going (Wi-Fi up, transcript still growing). Open the lid, turn the switch off, and the setting goes back to 0.
3. **Lid closed, on battery.** Same as step 2, unplugged. Also check the guard: with the floor set high enough to trigger (`defaults write com.agentwake.app batteryFloor -int 90` while the app is not running, then relaunch), the switch should read "coupé : batterie N %" and SleepDisabled should go back to 0. Set it back to 15 afterwards.
4. **Watchdog.** With SleepDisabled at 1 from the app, run `kill -9 $(pgrep -x AgentWakeApp)`. Within about 5 s, `pmset -g` should no longer show SleepDisabled 1 and no `~/Library/Application Support/AgentWake/sleep-disabled-owned.*` file should be left. launchd then restarts the app, disarmed.
5. **A real shutdown.** Save your work. Start a short agent task, arm with `agentwake shutdown arm --grace 10`, and let the task finish. After 10 s the countdown panel appears with a sound, and Return or "Annuler" stops it. Run it once to cancel and once to the end. At zero the Mac should shut down normally. Run `agentwake doctor` before this: the graceful request is only sent when the Apple-event permission says `granted`; otherwise the app shuts down through sudo (with the rule) or puts the Mac to sleep. The first time you arm, macOS shows the Automation dialog for AgentWake (asked at arm time, while you are at the Mac, never at shutdown time); the line under the switch and the `agentwake shutdown arm` output say so until you answer. After a refusal macOS does not ask again: the line then says what happens instead and where to change it (System Settings > Privacy & Security > Automation). Once with an unsaved document open in TextEdit, to see the refusal: the shutdown stops, the panel shows "veille dans N s si le Mac est encore allumé", and 90 s later the Mac goes to sleep (if you did not touch it) instead of shutting down; "Annuler" stops that. After the reboot, check that `pmset -g` does not show SleepDisabled 1 and that the app came back disarmed.
6. **Login.** Log out and back in (or reboot): the menu-bar icon should come back by itself, and "Lancer au démarrage" should be ticked.
