# Architecture

Last Track is one Swift package (SwiftPM only, Swift 6 language mode, runs on macOS 14 and later, built with the macOS 26 SDK) with six libraries and two executables. The design rule is that everything that decides is pure, and everything that touches the system sits behind a small protocol, so the whole app can run end to end in a dry-run mode and be tested with fakes.

## Modules

```mermaid
graph TD
    Core[LastTrackCore]
    Scan[LastTrackScan] --> Core
    Policy[LastTrackPolicy] --> Core
    Power[LastTrackPower] --> Core
    Control[LastTrackControl] --> Core
    UI[LastTrackUI] --> Core
    App[LastTrackApp<br/>menu-bar app] --> Scan & Policy & Power & Control & UI
    CLI[lasttrack<br/>command line] --> Scan & Power & Control
```

| Module | Role | Notable pieces |
|---|---|---|
| `LastTrackCore` | Models and seams. No I/O of its own beyond what is injected. | `Snapshot` and `WorkRule` (what counts as work), `PolicyState`, `PolicyInput`, `PolicyEffect`, `Settings`, `Tunables`, `LastTrackPaths` (every file location), the control protocol and status report types, `PopoverState`, `Config` (the setting table shared by the Settings window and `lasttrack config`: `ConfigKey`, `ConfigValue`, `ConfigAssignment`, `ConfigReport`), `EndAction`, `ManualHold`, `Notifications` (`NotificationEvent` and its wording), `AgentProviders` (`AgentProviding`, `AgentScanComposer`), and the protocols in `Seams.swift` (`ProcessInspecting`, `WallClock`, `PowerReading`, `PowerControlling`, `ShutdownExecuting`, `SystemSleeping`, `DisplayHolding`, `ScreenLocking`, `Notifying`, `ApplicationActivating`, ...) with their recording doubles |
| `LastTrackScan` | Reads Claude Code's files into a `Snapshot`. | `SessionScanner` (incremental, cached), `ClaudeFormats` (tolerant parsers), `SystemProcessInspector` (kill, sysctl, libproc; no subprocess), `FileProbe` |
| `LastTrackPolicy` | The decision state machine. | `Policy.step(state, input) -> (state, [effect])`. No clock, no I/O, no globals. |
| `LastTrackPower` | Everything that acts on or reads the system. | `SystemPowerController` (sudo + pmset, ownership flags, heartbeat, watchdog), `PowerCommands` (every external command and fixed script in one place), `SudoersRule` and `BootResetDaemon`, `Shutdown` (the shutdown steps), `AppleEvents` (loginwindow event and permission probe), `IdleAssertion`, `PowerProbe` (IORegistry, battery, thermal), `DryRunPowerController`, `EndActionSleep` (`pmset sleepnow` for the end action `sleep`), `DisplayHold`, `ScreenLock`, each with its dry-run twin |
| `LastTrackControl` | Local control channel and the CLI's logic. | `ControlServer` (Unix socket), `ControlClient`, `CLIParser`, `CLI`, `CLIRender` |
| `LastTrackUI` | SwiftUI views driven by a plain value. | `PopoverView` and its parts take a `PopoverState` and callbacks, so they render from sample data (`--render-preview <png>`, `--render-review <folder>`); `PanelModel` decides what each state shows; `SettingsView` (every `ConfigKey`, as a native grouped form) and `ClockChooserView` (the manual hold's clock time) render the same way; `MotionClock` and `MotionSchedule` drive every animation from one injectable clock and run no timer while nothing works; `Glass` holds the macOS 26 Liquid Glass calls behind `#available`, with a material fallback |
| `LastTrackApp` (executable) | Wiring. | `AppStore` (single source of truth, the tick loop), `CountdownPanel`, `LaunchAgent` (the login item file and the rule for which copy may be one), `FileEventLog`, `UninstallCleanup`, `SystemNotifier` (the notification centre, only inside an app bundle), `SystemApplicationActivator` (walks parent pids to the first regular app), `TitledWindow` (the Settings and clock-time windows) |
| `lasttrack` (executable) | The command-line client. | A thin `main.swift` over `LastTrackControl` |

## Text and languages

User-facing text lives in `LastTrackCore/Localization/`, apart from the logic. `Localization` is a protocol with one member per string (functions for the ones that take values or need a plural), and each language is a struct conforming to it: `English` and `French`. `Language` lists the languages and picks one once per process, in `Language.bootstrap()`, called first by both executables: `LASTTRACK_LANGUAGE`, then the `language` key in the app's defaults domain, then the preferred languages, then English. Code reads the strings through `L10n.current`.

Two rules keep machine output stable. JSON keys, state codes, the elapsed-time format and the log are the same in every language. The control socket answers in English unless a request carries a `language` field; the CLI sends its own language for human output and English for `--json`. The app builds each reply inside a synchronous `Language.withLanguage` scope, so a request in one language never changes the language of the popover. `PopoverState` holds values, not text, and the views turn it into text when they draw.

Shared mutable state that several threads touch goes through `Locked` in Core, a small wrapper over `OSAllocatedUnfairLock` (the standard library's `Mutex` needs macOS 15).

Each library has its own test target in `Tests/`.

## What counts as work

The scanner produces a `Snapshot`: sessions (id, pid, name, status, since, working directory, background command counts, children), where children are Agent-tool subagents and workflow agents. `WorkRule` in Core turns that into three different questions, and the difference matters:

- **Work present**: any working session (busy, or with a running child or background command), or a session that started waiting for the user less than `waitingPatience` (10 minutes) ago. This is what a shutdown waits for, and what `lasttrack wait` waits for.
- **Hold-work**: the narrower part that may keep the Mac awake. Suspended sessions and idle background commands (almost no CPU for 30 minutes under a session that is not busy) do not count.
- **Blocks the shutdown**: work present, or a session whose state cannot be told (unknown status, unrecognized file from a live Claude Code process, a busy session caught by the busy backstop), or a scan that could not read the sessions. These hold the shutdown off without ever counting as work or keeping anything awake.

The busy backstop: a session whose file says busy while the processes below its own (shells, tools, helpers) have not been active (by the background commands' CPU rule; the session process itself is left out, since its terminal redraws alone pass that rule) and its transcript has not changed size for 30 minutes (`Tunables.busyBackstopAge`) is marked `stalled` by the scanner, which makes it uncertain. It is the same uncertain state, not a second mechanism.

### Other agents

After the Claude Code scan, `AgentScanComposer` merges the providers built by `StandardAgentProviders`, in this order, over one process table per tick (the scanner's own when the composer is given the scan's time). Each provider skips the processes claimed before it and everything they started, so a tool run by a Claude session's Bash is that session's work, never a second row.

1. **Extra Claude Code folders** (`ClaudeRootsProvider`): `extraClaudeRoots`, then the folders named by `CLAUDE_CONFIG_DIR` in the environment of live Claude Code processes the default folder did not account for (only that variable is read; the process is the native `claude` binary, or the npm package run by `node`, `bun`, `deno` or `python`). A folder found in an environment is skipped (and named in doctor) when it is outside the home folder or in a place macOS guards with a privacy prompt (links are followed, so a link into such a place counts as that place); a sessions folder that cannot be read for lack of permission counts as one uncertain agent, not a blind scan. Up to eight folders in all, each scanned by its own `SessionScanner` under the default folder's rules; a row carries its folder's last path component as its profile.
2. **Codex** (`CodexRolloutProvider`): with a live `codex` process, the Codex folders are `~/.codex`, the `CODEX_HOME` of the app's own environment and the `CODEX_HOME` of each live Codex process (that one variable only), without duplicates and up to eight, under the same refusal rules as the Claude Code folders (a refused folder is named in doctor, and its Codex is left to the process provider). A Codex process that names its own folder is matched only to files in it. In each folder, the `rollout-*.jsonl` files under `sessions` that the process holds open (or, when its open files cannot be listed, those modified since it started) are tailed for `session_meta`, `task_started`, `task_complete` and `turn_aborted`. An open turn is busy until neither the file has grown nor the process tree has used CPU for `Tunables.busyBackstopAge` (the busy backstop below, one rule for both readers), uncertain after that; no open turn is idle. A Codex whose files cannot be read or are in an unknown format is left to the next provider.
3. **Process-only agents** (`ProcessAgentWatcher`): processes named in `ProcessOnlyAgents.builtInNames` or `customAgentNames`, the script a `node`, `bun`, `deno` or `python` process runs (an entry point in a `bin` folder, a package path, or the tool's own `-m` module), and any `codex` or `claude` left unclaimed. One row per tool and process tree (helpers fold into the topmost match), busy while the tree uses CPU, idle after 10 quiet minutes (`Tunables.processAgentQuietAge`), uncertain when its CPU cannot be read.

The owner-application lookup for a click on a row walks up the parent processes (`SystemProcessInspector.ancestors(of:)`, `ProcessAncestry`) to the first regular application.

## The tick

`AppStore` runs one tick every 2 seconds (`Tunables.tickInterval`). Ticks never overlap: a tick requested while one runs (a switch moved, a control request) runs right after it, and the commands queued meanwhile all go to that next step. A switching control request is answered by the tick that applied its command.

1. **Gather**, off the main actor. Two jobs run side by side: the scan (`SessionScanner.scan()`, then the providers above) and the power readings (IORegistry `SleepDisabled` and lid state, battery, thermal state, whether an ownership flag exists, and, once a minute, the privilege status with `sudo -n -l ...` and the Apple-event permission; at launch, after each administrator prompt and in doctor, also the two list-only probes that find a rule that also allows a shutdown). At the first tick it also does the launch-time reset of a hold left by a previous run. While the app owns `SleepDisabled = 1`, each tick also touches the heartbeat file.
   - **The scan has a deadline.** A tick waits at most 10 seconds (`AppStore.scanDeadline`, five ticks) for the scan. Past that the tick goes on blind: the scan counts as failed, so `status` and `doctor` say the sessions are unreadable and the end action waits. For at most 10 minutes (`AppStore.blindScanMemory`) the holds follow the sessions of the last scan that answered; after that nothing is held for agents. The battery, heat and time-limit guards run on fresh readings throughout. While a scan that missed its deadline has not returned, no new scan starts; when it returns, its answer is used on the next tick.
2. **Measure sleep.** How long the Mac really slept since the last tick is the growth of `mach_continuous_time` minus the growth of `mach_absolute_time`. A tick that was merely slow adds none.
3. **Step the policy** with `PolicyInput` (now, work summary, power readings, settings, privilege, queued commands, whether we own `SleepDisabled`, `sleptFor`).
4. **Execute the effects** in order, then update the countdown panel and publish a new `PopoverState` for the UI. The app opts out of App Nap for its whole life, so the 2 second cadence holds.

## The policy

`Policy.step` runs its stages in a fixed order: commands, work, lid-awake, idle-awake, display, lock on lid close, end action, notifications. The same input always gives the same output.

- **Commands** update a copy of the settings (and emit `saveSettings`), arm or disarm the shutdown, or cancel a countdown. Turning the lid switch off resets its scope to "while agents work", so "always" never outlives the request that asked for it; the end action sleep resets it the same way when it fires, so a wake with the lid closed does not hold the Mac awake again.
- **Lid-awake** (controls `SleepDisabled` only): off, needs permission (switch on, no rule), ready, holding, released by the battery guard, released by the thermal guard. It holds when the scope is "always", or hold-work is present, or hold-work ended less than 60 seconds ago.
- **Idle-awake** (the `PreventUserIdleSystemSleep` assertion, no privilege needed, independent of the lid switch): off, ready, holding, released by a guard. It follows hold-work plus the same 60 second tail.
- **Guards**, shared by both holds: on battery under the floor (15 % by default; the setting accepts 5 to 95, so the guard can always fire), a battery that exists but cannot be read for three ticks in a row, a serious or critical thermal state. A released hold is taken again only when the guard clears with hysteresis (battery 5 points above the floor or on AC; thermal back to nominal or fair).
- **Shutdown**: `disarmed`, `armed(grace, workSeen, idleSince)`, `countdown(grace, endsAt)`. Arming records whether work is present. The countdown starts only when work has been seen at or after arming and then none has been present, and nothing has blocked the shutdown, for the whole grace period. A countdown lasts 60 seconds and goes back to armed if work reappears, or to disarmed if you cancel. More than 10 seconds of real sleep restarts a running grace period or countdown in full. At zero the policy emits a final reset of `SleepDisabled`, releases the assertion if held, then `shutdown`, and becomes disarmed. The shutdown state is never persisted, so a launch is always disarmed.
- After a real shutdown the app steps the policy with `shutdownIssued`, so nothing is held again while the shutdown steps run.
- **End action.** The switch's countdown ends in `shutdown` or, with `endAction` set to `sleep`, in `sleep`: the same arming, grace, countdown, cancel paths and guards, the same releases first. A per-arm action becomes the setting; the action cannot change during a countdown. After `sleep`, nothing is held again until the Mac is seen asleep, a command arrives or 60 seconds pass, so a hold taken on the next tick cannot stop `pmset sleepnow`. When the release of `SleepDisabled` failed (it read back 1, or it threw), `pmset sleepnow` still runs once with no retry, and the result and the log say the sleep was requested but the Mac may still be awake.
- **Manual hold.** Held in the policy state only, so a launch never has one. While active it counts as work for both holds, the display and the end action; the guards and the lid time limit apply as usual. A clock going back moves its end back by the same amount.
- **Lid time limit.** A lid hold continuous for `lidHoldCapHours` (0: none) becomes `releasedTimeLimit`; it stays released, switch on, until a new "on". The count restarts whenever the hold breaks; an "on" sent while the switch is already on and holding does not restart it. The app mirrors the count to a `lid-hold.json` file while it runs and removes it when the hold ends or the app quits, so a relaunch after a crash in the same boot carries the count (or the reached limit) over.
- **Display and lock.** The display assertion follows hold-work and its tail while the lid is open, under the guards. A lid that reads closed after a step that read it open, during a lid hold, with no external display and `lockOnLidClose` on, emits `lockScreen`.
- **Notifications.** The policy decides each event once (every agent finished after a run of work, with nothing uncertain left; a waiting stretch reaching 30 seconds, not repeated at launch; a lid hold released by a guard or the limit; a countdown stopped by an uncertain session or a blind scan) and emits it whatever the settings say; the app filters.

### Effects

The policy never touches the system. It returns effects, and the app executes them.

| Effect | Executed by |
|---|---|
| `setSleepDisabled(Bool)`, emitted only on change | `PowerControlling`: `sudo -n pmset -a disablesleep 1\|0`, then a read-back |
| `holdIdleAssertion(Bool)`, only on change | `IdleAssertionCreating`: create or release one IOPM assertion |
| `shutdown` | `ShutdownExecuting`: the shutdown steps below |
| `saveSettings(Settings)` | `UserDefaults` |
| `sleep` | `SystemSleeping`: `pmset sleepnow`, after the releases (end action `sleep`) |
| `holdDisplayAssertion(Bool)`, only on change | `DisplayHolding`: one `PreventUserIdleDisplaySleep` assertion |
| `lockScreen` | `ScreenLocking`: lock at once, else sleep the display |
| `notify(NotificationEvent)` | `Notifying`, if `NotificationEvent.isEnabled(in:)` and the system allows it; the app fills the project folder name (never the session title) |
| `countdownStarted(endsAt)`, `countdownStopped` | `CountdownPanel` |
| `log(String)` | `EventLogging`: one English line, never transcript contents |

## The safety chain

The aim: the Mac is never left unable to sleep, and never shut down by surprise.

1. **Ownership flag.** Every time the app sets `SleepDisabled` to 1 it first writes a flag file `sleep-disabled-owned.<id>` in its support folder. It only ever resets a 1 that it set itself.
2. **Quit and signals.** Quit, SIGTERM, SIGINT and SIGHUP reset it.
3. **Watchdog.** Each hold also starts a small detached shell (`lasttrack-watchdog` in `ps`), whose parameters (app pid, flag path, heartbeat path, 180) arrive positionally. Every 5 seconds it checks that the app is alive and that the heartbeat file, touched on every tick while the app holds, is younger than 180 seconds. When the app has quit or crashed, or the heartbeat is 180 seconds old or more (a frozen app), it resets the setting through `sudo -n pmset -a disablesleep 0` if its own flag still exists, removes the flag and exits. A frozen app's hold therefore ends about 3 minutes after its last tick. After a sleep (a pass more than 30 seconds after the previous one) and at its start, the heartbeat's age is counted from that pass, so a waking app gets the whole 3 minutes to tick again; a missing heartbeat counts as old. Each hold has its own flag and watchdog, so an old watchdog cannot undo a newer hold. If the app comes back after the watchdog released its hold, it sees its flag gone while it believes it holds, and asks the controller again if the policy still wants the hold; the controller reads `SleepDisabled` back and takes a new flag and a new watchdog only if it reads 0.
4. **Launch reconcile.** At launch, a flag left behind by a previous run makes the app stop that watchdog and reset the setting.
5. **Re-assertion.** While holding, if `SleepDisabled` reads 0 although the flag exists (someone reset it), the app sets it again, at most every 30 seconds.
6. **Before every shutdown**, because the setting may survive a reboot.
7. **Boot-reset daemon.** A root `RunAtLoad` job that resets the setting at boot, only when a flag is present. See [SECURITY.md](../SECURITY.md).
8. **Retry discipline.** A failing write is retried with a capped exponential backoff (2, 4, 8 ... up to 60 seconds), not on every tick. A release refused because the rule disappeared is not retried until the rule is back, or once a minute at most, and never by opening a prompt. The lid row then says the Mac cannot sleep and offers a button that runs the one administrator prompt, started by you.

### The shutdown steps

The app never forces a shutdown. `ShutdownExecuting` runs these in order, and a cancellation flag is read between them so a cancel that lands while they run stops them:

1. Reset `SleepDisabled` (`pmset sleepnow` obeys it).
2. If the Automation permission is granted: start the detached follow-up helper (`lasttrack-shutdown-fallback`), then send the standard shut-down request (the Apple event `kAEShutDown`) to the login window, so apps can ask to save.
3. The helper waits 90 seconds. If the Mac is still up and nobody touched the keyboard or mouse (`HIDIdleTime`), it runs `pmset sleepnow` and reopens the app. A refused shutdown thus ends in sleep.
4. If the request cannot be sent, because the permission is not granted, was refused or is unknown, or the send fails (the helper is then stopped): `pmset sleepnow` at once, and nothing else. After a failed reset in step 1 it still runs, once, and is recorded as a sleep that may not have worked. This holds with or without the sudoers rule. In a dry run the last shutdown log line is always `dry-run: shutdown tier sleepNow (if the event cannot be sent): /usr/bin/pmset sleepnow`.

While the end action is "shut down" and the permission is not granted, every text a person reads says "sleep": the armed reminder in the panel, the countdown title and its spoken text, and the replies of `lasttrack status` and `lasttrack shutdown arm`. `doctor` words the permission rows the same way.

A `shutdown-pending` marker records the fire time and the helper's pid. Any command, work coming back or a wake cancels the helper; quitting the app never does; a copy reopened by the helper adopts the marker and holds nothing.

## The login item

`LaunchAgentFile` writes `~/Library/LaunchAgents/dev.lasttrack.app.plist` (`RunAtLoad`, restarted after a crash only, Aqua sessions only) with the path of the running copy's executable, so a copy in `/Applications` works as well as one in `~/Applications`; `scripts/install.sh` writes the `~/Applications` path with the same keys. It only writes or removes the file and never runs `launchctl`; the change takes effect at the next login. A running copy that cannot stay in place (a path with `/AppTranslocation/`, a path under `/Volumes/`, or a folder named `build` or `.build` in the path) is refused: nothing is written and the panel shows a line until the next attempt or launch. The switch reads on only when the file exists, points at an executable that exists, and that executable is the running copy; `lasttrack doctor` says where the file points when it does not. The CLI looks for the app to start in `~/Applications`, then `/Applications`.

## Building

Building needs the macOS 26 SDK or newer and Swift 6, so Xcode 26 or 27 (both built and tested in CI). The Command Line Tools for Xcode 26 or 27 are enough to build the app bundle (`scripts/build-app.sh`, `make app`); without the full Xcode there is no `actool`, so the bundle carries the classic icon only (no `Assets.car`, no `CFBundleIconName`) and the script says so on stderr. Everything else is the same. A release (`scripts/release.sh`, `make release-zip`, the release workflow) needs the full Xcode and the layered icon, and refuses a bundle without it. `scripts/check-icon.sh [--require-layered] <bundle>` prints `icon: layered` or `icon: classic`; `make test-scripts` tests it without a build. Running the tests needs the full Xcode, because the test framework is not in the Command Line Tools. The sources avoid `@Entry`, `#Preview` and `@Previewable`, whose macro plugins ship only with Xcode; a test enforces that.

## Control channel and the command line

The app serves a Unix socket (`control.sock`, mode 0600, in a 0700 folder; see [SECURITY.md](../SECURITY.md)). One JSON request line in, one JSON line out. Requests: `status`, `setLidAwake`, `setKeepAwakeWhileWorking`, `armShutdown` (with an optional `action`), `disarmShutdown`, `cancelCountdown`, `startManualHold`, `stopManualHold`, `config`, `setConfig`, `doctor`. The client side lives in the same module, so `lasttrack` is a thin executable.

`status`, `agents` and `wait` work without the app, because the CLI links the scanner and scans for itself, with the same providers and the saved settings (`AgentScan`); `config list` and `config get` read the settings file then (the dry-run domain in a dry run, `CLIEnvironment.settingsDefaults`). Commands that change a switch need the app and start the installed one if it is not running. The CLI never writes a power setting itself; switches change only through the app.

## Dry run

`--dry-run` (or `LASTTRACK_DRY_RUN=1`) swaps the system implementations for `DryRunPowerController` and a logging shutdown executor. Every system action becomes a log line that starts with `dry-run:` and shows the exact command that would have run. A dry-run instance uses its own socket, lock, ownership-flag names, shutdown marker, settings domain and log, so it runs next to the installed app without answering for it or touching its files. The dry-run client talks only to the dry-run socket, never starts the installed app, and marks its switching requests so that a real instance refuses them. `LASTTRACK_CLAUDE_ROOT`, `LASTTRACK_CODEX_ROOT` and `LASTTRACK_SUPPORT_DIR` redirect the scanned folders and the support folder in dry run only; a real instance ignores them.

## Where to look

| To change... | Start in |
|---|---|
| What counts as an agent, how files are read | `LastTrackScan/SessionScanner.swift`, `ClaudeFormats.swift`, `LastTrackCore/Snapshot.swift` |
| When something is held or the shutdown starts | `LastTrackPolicy/Policy.swift`, `LastTrackCore/PolicyTypes.swift`, `Tunables` in `Basics.swift` |
| A system command or a fixed script | `LastTrackPower/PowerCommands.swift`, `SudoersRule.swift` |
| The shutdown steps | `LastTrackPower/Shutdown.swift`, `AppleEvents.swift` |
| The login item | `LastTrackApp/LaunchAgent.swift` |
| The watchdog and its heartbeat | `LastTrackPower/PowerCommands.swift`, `SystemPowerController.swift` |
| A CLI command or its output | `LastTrackControl/CLIParser.swift`, `CLI.swift`, `CLIRender.swift`, and `ControlProtocol.swift` in Core |
| The popover | `LastTrackUI/` |
| The tick and the wiring | `LastTrackApp/AppStore.swift` |
| A setting, its range or its name in `lasttrack config` | `LastTrackCore/Config.swift`, `Settings.swift` |
| The skill and its plugin packaging | `skill/lasttrack/SKILL.md`, `.claude-plugin/plugin.json` and `marketplace.json` (check with `claude plugin validate .`; `scripts/check-version.sh` keeps the plugin version equal to the app's) |
| Agents other than Claude Code's own folder | `LastTrackCore/AgentProviders.swift`, then a provider in `LastTrackScan/` |
