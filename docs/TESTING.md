# Testing

## Automated tests

```sh
swift test        # or: make test
```

The suite (swift-testing, one target per library) runs with fakes for everything that touches the system: the process table, the clock, power readings, the command runner, the Apple events and the shutdown tiers. It never writes a power setting and never sends a shutdown, restart, logout or sleep event. At the time of writing it is about 760 tests in 65 suites and finishes in under twenty seconds once built.

A few tests are opt-in. One scans your real `~/.claude` with the production process inspector, prints what it found (names, states, counts and timings, never message contents) and measures the cost of a scan. Two more read your Codex rollout files with the Codex line reader and time the whole scan with every provider; they print counts and timings only:

```sh
LASTTRACK_LIVE_SCAN=1 swift test --filter LiveScan       # the Claude Code scan
LASTTRACK_LIVE_SCAN=1 swift test --filter "liveCodex|liveComposed"
```

To see what the app would do without doing it, run a dry-run instance; see [CONTRIBUTING.md](../CONTRIBUTING.md#dry-run-rules). A dry-run instance can be pointed at a fake Claude Code folder (`LASTTRACK_CLAUDE_ROOT`), a fake Codex folder (`LASTTRACK_CODEX_ROOT`) and fake power readings (a `simulated-power.json` file in its support folder), so every rule can be walked through by hand:

```sh
# a session that works, then waits, then is done (any live process named claude will do)
echo '{"pid":<pid>,"sessionId":"<uuid>","cwd":"/work/demo","status":"busy","statusUpdatedAt":<epoch ms>}' > "$LASTTRACK_CLAUDE_ROOT/sessions/<pid>.json"
# the lid closes, on battery at 10 %, no external display
echo '{"lidClosed": true, "onBattery": true, "batteryPercent": 10, "externalDisplayConnected": false}' > "$LASTTRACK_SUPPORT_DIR/simulated-power.json"
```

The file's keys (`lidClosed`, `onBattery`, `batteryPercent`, `thermal`, `externalDisplayConnected`, `batteryUnreadable`) replace the live readings while it exists; delete it to go back to the hardware. A real instance never reads it. The lock on lid close, the guards and the notifications then show up as `dry-run:` lines in the log.

## Manual checks only a person can run

Everything above is tested with fakes and in dry-run mode. The steps below need your password, your lid or a real shutdown, so they are yours to run after installing. Save your work first, and keep the log open in a terminal while you do them:

```sh
tail -f ~/Library/Logs/LastTrack/lasttrack.log
```

The controls are named here by what they do; their on-screen labels come from the string table in `Sources/LastTrackCore/Localization` and depend on the app's language.

1. **Privilege prompt.** Turn on the lid-closed switch, then tap the authorization line under it. You should get exactly one administrator dialog. Afterwards:
   - `ls -l /etc/sudoers.d/lasttrack` shows `-r--r----- root wheel`;
   - `sudo -n -l /usr/bin/pmset -a disablesleep 1` exits 0 without asking for a password;
   - `lasttrack doctor` says the rule is installed.

   Run it a second time and cancel the dialog: the switch should stay on its authorization line and the log should say the prompt was cancelled. If the rule is installed but `sudo -n -l` still refuses, `/etc/sudoers` lacks `#includedir /private/etc/sudoers.d`.

2. **Lid closed, on AC.** With an agent working and the switch on, check that `pmset -g | grep -i sleepdisabled` prints `SleepDisabled 1` (it prints nothing when the setting is off) and the menu-bar icon shows the held-awake symbol. Close the lid for a few minutes; the agent should keep going (Wi-Fi up, transcript still growing). Open the lid, turn the switch off, and the line disappears.

3. **Lid closed, on battery.** Same as step 2, unplugged. Also check the guard: with the floor set high enough to trigger (`lasttrack config set batteryFloor 90`), the lid row should say the hold was cut because of the battery, and the `SleepDisabled 1` line should disappear. Set the floor back to 15 afterwards.

4. **Watchdog.** With `SleepDisabled` at 1 from the app, run `kill -9 $(pgrep -x LastTrackApp)`. Within about 5 seconds, `pmset -g` should no longer show `SleepDisabled 1`, and no `~/Library/Application Support/LastTrack/sleep-disabled-owned.*` file should be left. launchd then restarts the app, disarmed.

5. **A real shutdown.** Run `lasttrack doctor` first: the graceful request is only sent when the Apple-event permission says `granted`; otherwise the app shuts down through sudo (with the rule) or puts the Mac to sleep.
   - Start a short agent task, arm with `lasttrack shutdown arm --grace 10`, and let the task finish. After 10 seconds the countdown panel appears with a sound, and Return or the cancel button stops it. Run it once to cancel and once to the end. At zero the Mac should shut down normally.
   - The first time you arm, macOS shows the Automation dialog for the app (asked at arm time, while you are at the Mac, never at shutdown time); the line under the switch and the output of `lasttrack shutdown arm` say so until you answer. After a refusal macOS does not ask again: the line then says what happens instead and where to change it (System Settings > Privacy & Security > Automation).
   - Once with an unsaved document open in TextEdit, to see the refusal: the shutdown stops, the panel says the Mac will sleep in N seconds if it is still on, and 90 seconds later the Mac goes to sleep (if you did not touch it) instead of shutting down; the cancel button stops that.
   - After the reboot, check that `pmset -g` does not show `SleepDisabled 1` and that the app came back disarmed.

6. **Boot-reset daemon.** With the daemon installed (`lasttrack doctor` says so), leave a flag file behind on purpose: with `SleepDisabled` at 1 from the app, hold the power button to force a power-off, or pull the power. After boot, `pmset -g` should not show `SleepDisabled 1` and no `sleep-disabled-owned*` file should be left. Skip this step if you are not willing to force a power-off. It cannot tell you whether the setting would have survived the reboot without the daemon; that stays an open question, see [SECURITY.md](../SECURITY.md#known-limits).

7. **Login.** Log out and back in (or reboot): the menu-bar icon should come back by itself, and the launch-at-login entry in the footer menu should be ticked.

8. **Uninstall.** Run `scripts/uninstall.sh`, accept the one administrator dialog, and check that `/etc/sudoers.d/lasttrack` and `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` are gone and `pmset -g` does not show `SleepDisabled 1`.

9. **Older macOS.** The package declares macOS 14 as its minimum, but it has only been run on macOS 26. On a Mac with macOS 14 or 15, install a build made on macOS 26 (Xcode 26 does not install on macOS 14), then check that the popover opens and lists agents, that both switches and the shutdown countdown behave as on macOS 26, and that the switch track changes colour as the thumb slides.

10. **End action sleep.** Choose "sleep" beside the switch (or `lasttrack shutdown arm --action sleep --grace 10`), turn the lid-closed switch on with `lasttrack awake on --always`, start a short agent task and let it finish. The countdown panel says the Mac will go to sleep; at zero the Mac sleeps (no Automation dialog). The app lets go of its holds first, so `pmset -g` does not show `SleepDisabled 1` on waking (even though the lid switch was on), and `lasttrack status --json` shows the lid scope back to `agents`: the sleep ends `--always`. After waking, the end-action switch is off (it fires once); the action stays "sleep" until you change the selector. Also try cancelling the countdown with the button and with Return, and check the Mac does not sleep.

11. **Lock on lid close.** With no external display, the lid-closed switch on and an agent working (the lid row says it holds), close the lid, wait a few seconds and open it: the lock screen should ask for your password. Repeat with "Lock the screen when the lid closes" off in Settings: no lock. With an external display connected, closing the lid should not lock. `lasttrack doctor` shows a "password after sleep" line only when macOS lets that setting be read without privilege; recent versions do not, so check System Settings > Lock Screen yourself.

12. **Display kept on.** Turn on "Keep the display on" in Settings, set the display to turn off after one minute in System Settings, and leave an agent working without touching the Mac: the display should stay on, and turn off about a minute after the work ends (60 s tail plus the system delay).

13. **Lid time limit.** Set `lasttrack config set lidHoldCapHours 1`, keep an agent working for over an hour with the lid-closed switch on: the hold is released ("time limit"), `pmset -g` no longer shows `SleepDisabled 1`, and the switch stays on. Turning the switch on again starts a new hour.

14. **Notifications.** Run `lasttrack doctor`: it says notifications are not asked yet. In Settings, turn "Notifications" on: macOS asks once, and nothing in the app asked before that click. Then check each event, one at a time, with its own switch on and the others off:
   - *Every agent is done*: let an agent finish; one banner, once per run of work, not one per subagent.
   - *A session waits for you*: leave a session waiting for 30 seconds; one banner per waiting stretch.
   - *The lid-closed hold is released*: with the lid switch on and an agent working, set `lasttrack config set batteryFloor 90` while on battery, or `lasttrack config set lidHoldCapHours 1` and wait an hour; the banner names the reason (battery, heat, time limit). Put the settings back.
   - *A guard stopped the countdown*: arm the end action, let the agents finish so the grace period runs, then start a session in an unknown state or unplug at low battery with the lid hold on; the banner gives the reason.

   A click on a banner opens the panel. The waiting banner names the project folder, not the session's title; with "Hide project names" on, it names nothing. Until notifications are on or the hint is dismissed, the panel shows one quiet line offering them. If macOS refuses (a build without a Developer ID may be refused), the Settings window says so plainly, nothing else changes, and `lasttrack doctor` reports it.

15. **Row click.** With a Claude Code session running in a terminal and another in an editor, click each row in the panel: the terminal, then the editor, comes to the front. A session started under tmux or by launchd brings nothing forward.

16. **A real Codex turn.** Start a Codex task in the CLI or the desktop app that runs for more than a minute. A Codex row appears while the turn runs, named after the working folder, and leaves when the turn completes (`lasttrack agents --json` says `"tool": "codex"` and `"source": "rollout"`). While it works the Mac stays awake; arm the end action with `--grace 10` and check it waits for the turn. Interrupt the turn with Esc: the row should leave within a few seconds. This reader has been run against real rollout files only read-only, with no Codex process alive, so this check is the first real one.

17. **Other tools.** Start `gemini`, `opencode` or another tool from the built-in list: a row with the tool's name appears, works while it uses CPU, and goes idle after 10 quiet minutes. Add a name with `lasttrack config set customAgentNames mytool` and check a process of that name shows up on the next tick. These links between a process and its files were checked with stand-ins only, not with every real tool.

18. **Claude folder.** Start Claude Code with `CLAUDE_CONFIG_DIR=~/.claude-test claude`: its session appears with the folder's name on the row, and `lasttrack doctor` lists both folders.

19. **Keep awake by hand.** From the panel menu choose "Keep Awake" for one hour: a badge with the time left appears under the header, `lasttrack status` says the idle-sleep hold is kept by hand, and an armed end action waits for it. Stop it from the menu; relaunch the app with a hold running and check it is gone.
