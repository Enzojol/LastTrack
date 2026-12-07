# Security

This document is written for a skeptical reader. It says what the app can do with elevated rights, what it cannot, what an attacker who already runs code as you gains from the privileges it asks for, and how to remove all of it. Everything below was checked against the code. Where something is assumed rather than tested, it says so.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting. Open <https://github.com/Enzojol/LastTrack/security/advisories/new>, or the repository's **Security** tab and then **Report a vulnerability**. That opens a private advisory visible only to you and the maintainers. The owner switches the feature on when the repository becomes public; if the link says it is not available yet, wait for that rather than opening an issue. Please do not open a public issue for a vulnerability, and do not post exploit details in discussions or pull requests.

Include the version (`lasttrack --version`), the output of `lasttrack doctor`, what you did, what you expected and what happened. No version has been released yet, so the `main` branch is what is supported. Once a first version is released, the latest released version will be the supported one, and this paragraph will say so. Reports are handled on a best-effort basis by volunteers; expect an acknowledgement within about a week.

## What runs with root

Two things, both installed by one administrator prompt that you start and approve yourself:

1. A sudoers rule, `/etc/sudoers.d/lasttrack` (mode `0440`, `root:wheel`).
2. A launch daemon, `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` (mode `0644`, `root:wheel`).

Nothing else in the app runs as root. The app, the command-line client and the helper scripts it starts all run as your user. The app never asks for an administrator password on its own: the tick loop, the quit path, the watchdog and the launch-time reset never open a prompt. Only a click of yours does (the authorization line under the lid-closed switch, the reset button, or the uninstall script).

The prompt runs `/usr/bin/osascript` with `do shell script ... with administrator privileges`. The script text is built from constants, your user name and your home folder path. The user name must start with an ASCII letter or an underscore, continue with ASCII letters, digits, underscores, hyphens or full stops, and be at most 255 characters; it is checked on Unicode scalars, so no look-alike or control character passes. A name that sudoers would read as an alias (a capital letter followed only by capitals, digits and underscores, such as `ALL`) or as the start of a declaration (`Defaults`, `User_Alias`, `Runas_Alias`, `Host_Alias`, `Cmnd_Alias`, `Cmd_Alias`) is refused. The home folder must be an absolute path with no single quote, no control character and no `.`, `..` or empty component. A name or a path that fails any of this installs nothing, and the panel says why. The script writes each file to a temporary file created by root under `umask 077`, validates it (`visudo -cf` for the rule, `plutil -lint` for the daemon), and only then installs it with `install -m ... -o root -g wheel`. No user process can swap the content between the check and the install.

## The sudoers rule

The whole file is one line:

```
<your user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

sudo matches an argument list exactly when the rule spells one out, and there is no wildcard here. `pmset -a displaysleep 1`, `shutdown -h now` and `pmset -a disablesleep 1 ; anything` all still ask for your password. The binary is in a system location protected by SIP.

The rule grants the two writes of the lid-closed mode and nothing else. The app never forces a shutdown and the rule does not allow one.

| Command | Why it is needed |
|---|---|
| `/usr/bin/pmset -a disablesleep 1` | The lid-closed switch. A power assertion does not stop the sleep that closing the lid triggers; this setting does. It is the only thing the app writes to the power configuration. |
| `/usr/bin/pmset -a disablesleep 0` | Giving it back. Used when you switch off or quit, by the watchdog after a crash or a freeze, at launch to clean up after a previous run, and before every shutdown. Without it a hold could not be undone without a password. |

The administrator prompt is therefore only for the lid-closed mode. If you never use that switch, you never need to grant it.

The app checks that the rule is present with `sudo -n -l /usr/bin/pmset -a disablesleep 1`, at most once a minute. That command lists what is allowed and changes nothing. It does leave a line in the system log each time sudo runs, which is why the check is rate-limited.

### A rule written by an earlier build

An earlier build wrote a rule that also allowed `/sbin/shutdown -h now` without a password. This build never runs that command. Such a rule still counts as installed for the lid-closed mode, but it leaves a standing way for any process of your account to turn the Mac off without saving, so the app looks for it. At launch, after each administrator prompt and in `lasttrack doctor` it runs two more list-only probes, `sudo -n -l /sbin/shutdown -h now` and `sudo -n -l /sbin/shutdown -r now`. If the first succeeds and the second does not, the rule is the earlier one: `doctor` says so, and the panel shows a line under the lid-closed switch with a "Reinstall permission" button. Reinstalling writes the two-command rule over the old file. Whoever upgrades from an earlier build must do it once. If both probes succeed, some other sudo rule (for example `NOPASSWD: ALL`) lets the account shut the Mac down; reinstalling would not change that, so the app says nothing about it. The probes change nothing and leave a line in the system log each time sudo runs. The app cannot read the rule file (it belongs to root), so these probes are the only way it knows.

### What an attacker who already runs as you gains

Be clear about the threat: the rule is a standing permission for your user account, not for the app. Any program running as you can run those two commands without a password, whether or not Last Track is running. A malicious npm install script, a compromised editor extension or a hijacked agent is such a program. What it gains:

- It can keep the Mac from sleeping, including with the lid closed in a bag. Result: heat and a flat battery. No data is exposed by that.
- It can undo the app's own hold. Result: the Mac sleeps when the app meant it to stay awake.

What it does not gain: any other command as root, a shutdown included (a rule from an earlier build is the exception, see above, and the app asks you to replace it); the ability to edit or replace the rule or the daemon (both files are owned by root); any read access it did not already have. An attacker who already runs as you can already delete your files and read your documents, so the rule adds two narrow capabilities to that position, both about sleep.

Nothing user-writable is ever executed as root. In particular the app bundle (in `~/Applications` or `/Applications`) is not referenced by the rule or by the daemon, so replacing the app does not yield root.

The rule and the daemon belong to one account. They name one user and one support folder, so a second account on the same Mac that installs the permission replaces them, and the first account's lid-closed mode then asks for a password again.

## The boot-reset daemon

Why it exists: a lid-closed hold (`SleepDisabled = 1`) set by the app has to be undone. The app does that on quit, a watchdog does it after a crash, and the next launch does it if both failed. This daemon covers the case where none of them got to run, for example a power cut with the hold active. Last Track assumes `disablesleep` can persist across a reboot (public reports say it does; this has not been tested here), so it resets the setting rather than relying on the reboot.

What it is: a property list in `/Library/LaunchDaemons`, `RunAtLoad`, no `KeepAlive`. It is not loaded when you install it; launchd loads it at the next boot, which is the only time it runs. Its `ProgramArguments` are a fixed `/bin/sh -c` script, a name for `ps`, and one positional argument: `<your home folder>/Library/Application Support/LastTrack`, built from your account's real home folder, so a home outside `/Users` works. The script, in plain words:

1. Take the folder argument. Exit silently unless it is an absolute path that ends in `/Library/Application Support/LastTrack`.
2. Exit silently if the path holds a `./`, `../` or `//` component.
3. Look for Last Track's ownership flag files in that folder: `sleep-disabled-owned` and `sleep-disabled-owned.*`. Exit silently if there is none.
4. Only then run `/usr/bin/pmset -a disablesleep 0`, and delete the flag files if that succeeded.

The dry-run flags (`sleep-disabled-owned-dry-run.*`) never match. Without a flag the daemon does nothing, so a `SleepDisabled` that someone else set is never touched.

Why a user-writable file cannot steer it. The script and its arguments are inside a root-owned plist; no file you can write is executed, sourced or parsed for content. The only thing the script looks at in your folder is whether files with those names exist. So what can a user-level attacker do with it?

- Create a flag file, so that the next boot runs `pmset -a disablesleep 0`. That command is one the rule already lets the same attacker run at any time.
- Plant a symlink at the folder path or at a flag file. `[ -f ]` follows symlinks, but `rm -f` never follows one to delete its target, and the glob only matches names beginning with `sleep-disabled-owned`. The worst case is that root deletes a file with exactly that name pattern in a directory the attacker chose. Nothing is read from it or run from it.

If your user name or your home folder path fails the checks listed under "What runs with root", the installer refuses and nothing is installed.

## The control socket

The app listens on `~/Library/Application Support/LastTrack/control.sock`, a Unix domain socket. The folder is created with mode `0700` (or tightened to it if it already exists and is yours) and the socket is `chmod`ed to `0600` before it starts listening, so there is no window with a wider mode. An instance lock (`control.lock`, taken with `flock`) means a second copy exits without touching the socket. A stale socket file is removed only by the lock holder, and only if nothing answers on it; a path occupied by something that is not a socket is left alone.

Protocol: one JSON request line (at most 1 MiB) in, one JSON line out, then the connection closes. Each connection has a short deadline.

There is no authentication beyond the file permissions. Any process running as you can talk to the socket and flip the switches, including arming the shutdown. That gives it nothing the sudoers rule did not already give it, and it is the reason the socket is local and not on a network port. Other users on the Mac cannot reach it; root can, as always.

Since the Settings window and `lasttrack config set` share this socket, any process running as you can also change a setting through it. That is a larger surface than the switches alone, so here is what a setting can do. None of them gives a process more than it already had as you. The folders in `extraClaudeRoots` must be absolute (or start with `~/`) and are read under the rules above, read-only, up to 8 in all. `customAgentNames` adds a process name to watch; it runs nothing. `endAction`, `grace`, `batteryFloor` and `lidHoldCapHours` change when the app holds or ends things, within the guards (a time limit of 0 means no limit; the battery floor accepts only 5 to 95 %, so the battery guard can always fire, and the heat guard cannot be switched off). `notifications` can be turned on from the socket only once macOS has been asked, which only the click in the Settings window does: before that the request is refused, so no prompt can be raised remotely and the switch never says on while nothing can be delivered. Every value is validated before it is applied, a refused one changes nothing, and the end action cannot be changed while a countdown runs. Each setting change is logged by key only, never by value.

Requests sent by `lasttrack --dry-run` carry `"requireDryRun": true`, which a real instance refuses. This is a guard against test mistakes, not a security boundary.

## What is read, and what is stored

Under `~/.claude` the app reads, read-only: `sessions/*.json` (never the `.key` files next to them), transcript title lines in `projects/*/<sessionId>.jsonl`, subagent metadata and workflow journals under `projects/*/<sessionId>/`, and timestamps and sizes of those files. It never opens `*.key` or `.credentials.json`. It also reads your own processes' pids, parent pids and CPU time, and the command line of processes under a live Claude Code session, only to recognise the marker of Claude Code's background-shell snapshots. Beyond that:

- From each live Claude Code process that no folder accounts for (the `claude` binary, or Claude Code run by `node`, `bun`, `deno` or `python` as its npm package), one environment variable, `CLAUDE_CONFIG_DIR` (same-user process information; no other variable is kept), and then that folder under the same rules as `~/.claude`, but only when it is in your home folder and outside the places macOS guards with a privacy prompt (Documents, Desktop, Downloads, iCloud Drive, cloud storage, other apps' containers). Links are followed, so a link into one of those places is refused too. A folder elsewhere is not read, so no macOS prompt appears without you asking; `lasttrack doctor` names it. A folder you add in Settings is read wherever it is.
- Codex folders come from three places: `~/.codex`, the `CODEX_HOME` of the app's own environment when it is set, and the `CODEX_HOME` of each running Codex process (again that one variable only, with the same rules and the same refused places as for Claude Code folders; `doctor` names a folder left unread). In those, only while a Codex process runs: the plain `sessions/**/rollout-*.jsonl` files it holds open, for the session id, its folder and the start and end of each turn. To know which, the app lists the paths of the files each Codex process has open (same-user process information, no privilege) and keeps only the rollout file names inside that folder. Never `auth.json`, the history or the configuration. At most 8 Claude Code folders and 8 Codex folders are scanned.
- For other agent tools, the process name, and for `node`, `bun`, `deno` and `python` processes the command line once, of which only a matched tool name is kept.

[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) lists every file and field.

Some of those files are JSON lines that also hold message text. The parser extracts the few fields it needs (a title, a timestamp, an id, a state) and drops the rest at once; lines longer than a small cap are not parsed for titles at all. Message contents are never stored, never logged and never sent anywhere.

What the app keeps:

| Where | What |
|---|---|
| Memory only | Session titles, working directories, ids and states, shown in the popover and returned by `lasttrack status` and `agents` |
| `~/Library/Application Support/LastTrack/` | The socket and lock, ownership flags (small marker files holding process ids), the heartbeat file `sleep-disabled-heartbeat` (only its modification time matters; touched on every tick while the app holds `SleepDisabled`), a marker for a shutdown that just fired (a time and a helper's pid), and while the lid-closed hold runs, its start time and the boot time (so a crash relaunch keeps the time limit; removed when the hold ends or the app quits) |
| `~/Library/Logs/LastTrack/lasttrack.log` | One English line per state change and per system action; no session names, no working directories, no transcript contents. A line about a failure can include the path of a file the app manages (its socket, a marker, the login item), which is under your home folder and so contains your user name. Rotated once at 2 MiB |
| The `dev.lasttrack.app` preferences domain | The settings: lid-closed switch and scope, idle-sleep setting, battery floor, grace period, waiting patience, end action, lid-closed time limit, display and lock options, countdown sound, notification switches, extra agent command names and Claude Code folders, the dismissed notification hint, and the `language` key (written only when you pick a language in Settings or with `lasttrack config set language`). The shutdown switch and the manual keep-awake are never saved |

`lasttrack status` and `lasttrack agents` print session titles and working directories, which are often project names. Look at them before pasting them anywhere public. `lasttrack doctor` prints versions and permission states only, and no session names.

## Network

The app makes no network connection: no telemetry, no update check, no crash reporting. It has no listening network port; the only socket is the local Unix one. The package has no third-party dependency. You can check:

```sh
grep -rnE 'URLSession|import Network|AF_INET' Sources
```

finds nothing. The project starts local programs only, each by absolute path and with an argument array; the only shell strings are fixed scripts: the administrator prompt's `do shell script` described above, and the three `/bin/sh` scripts listed here. The programs, by what starts them:

- The app: `/usr/bin/sudo` (for the two `pmset` writes, and for the list-only probes `sudo -n -l ...` described above, which name `/usr/bin/pmset` and `/sbin/shutdown` without running them), `/usr/bin/pmset` (`sleepnow` for the sleep end action, `displaysleepnow` for the lock fallback, and `-a disablesleep 0|1` through sudo), `/usr/bin/osascript` (only to show the administrator prompt) and `/bin/sh` (for three fixed scripts that take their parameters positionally: the crash and freeze watchdog, the shutdown follow-up and the boot-reset script).
- The `lasttrack` client: `/usr/bin/open`, to start the installed app when a switch command needs it and it is not running.
- Inside the watchdog: `/bin/date`, `/bin/sleep`, `/usr/bin/stat`, `/bin/rm`, `/usr/bin/sudo` and `/usr/bin/pmset`.
- Inside the shutdown follow-up: `/bin/sleep`, `/usr/sbin/ioreg` and `/usr/bin/awk` (to read how long the keyboard and mouse have been idle), `/bin/date`, `/usr/bin/pmset` and `/usr/bin/open`.
- Inside the boot-reset daemon: `/usr/bin/pmset` and `/bin/rm`.
- Inside the root script of the administrator prompt: `/usr/bin/mktemp`, `/usr/bin/printf`, `/usr/sbin/visudo`, `/usr/bin/plutil`, `/usr/bin/install` and `/bin/rm`; the removal script adds `/usr/bin/pmset`.
- In the screenshot mode that makes the README images (a capture flag of the app, not part of normal use): `/usr/sbin/screencapture`.

`/sbin/shutdown` is never run; it is only named in the probes. The process list is read through the kernel interfaces (sysctl and libproc), not by starting `ps`. The scripts in `scripts/` run only when you run them, and none of them calls `sudo`.

## The shutdown path

The app never forces a shutdown. An armed shutdown sends the system's own shut-down request, a standard Apple event to the login window, so other apps can ask about unsaved documents. That needs the Automation permission, which macOS asks for once, at the moment you arm. The app probes the permission without prompting. The sequence is: reset `SleepDisabled`, start the detached follow-up helper, send the event. If an app refuses to quit because of unsaved work, the helper waits 90 seconds and, only if nobody touched the keyboard or mouse in the meantime, runs `pmset sleepnow` and reopens the app. It uses no `sudo` and never forces a power-off.

When the request cannot be sent (the Automation permission is not granted, was refused or is unknown, or the send fails), the Mac is put to sleep at once with `pmset sleepnow` and nothing else happens, whether the sudoers rule is installed or not.

## Notifications, sleep and the screen lock

**Notifications** go through the system notification centre and are off until you turn them on in Settings; that click is the only time macOS is asked (the command line and the socket never ask). They carry the event, and, unless you turn on "Hide project names", the name of the session's project folder; never the session's title (Claude Code derives it from the conversation, and macOS keeps delivered notifications) and never message contents. Clicking one only opens the panel. If the system refuses (a build without a Developer ID may be refused), the Settings window says so and nothing else changes. In a dry run a notification is a log line.

**The sleep end action** uses no privilege and no Automation permission. When the countdown ends the policy has already released every hold the app owns, then the app runs `pmset sleepnow`, the same unprivileged call the shutdown follow-up uses. If `SleepDisabled` could not be reset (it read 1 afterwards, or the reset threw), the app still runs it once, with no retry, and records the sleep as requested while the Mac may still be awake: the log line reads `pmset sleepnow ran but SleepDisabled could not be reset: the Mac may still be awake`. It is not covered by the sudoers rule and does not need to be. The action fires once; the switch is off afterwards.

**The display hold** (`keepDisplayOn`, off by default) is an IOKit power assertion, released when the work ends or the lid closes.

**The lock on lid close** (on by default) fires when the lid closes while the app's own lid-closed hold is active and no external display is connected. It resolves the login framework's immediate-lock call at run time, by name. That function is private API: it is not documented or promised by Apple, so it can change or disappear in a macOS update. If it cannot be resolved, the app puts the display to sleep with `pmset displaysleepnow`, which locks only if the Mac asks for a password at once (`lasttrack doctor` says whether it does when the screen saver preferences hold that setting; recent macOS versions keep it out of reach without privilege, and doctor then leaves the line out). The app never scripts System Events or the login window for this. It is on by default: a Mac that stays awake with the lid shut should not sit unlocked.

**Reading another process's environment.** To find sessions kept in another folder, the app reads one variable from the environment of a process: `CLAUDE_CONFIG_DIR` from each Claude Code process that no folder already accounts for, and `CODEX_HOME` from each Codex process. It uses the same-user process information that `ps` uses (through `sysctl`), needs no privilege and no permission, reads each process once, and keeps nothing else from the environment (which may hold secrets). The value is a folder path, used to scan that folder read-only.

**Reading Codex rollouts.** Only while a Codex process runs, the app tails the plain `rollout-*.jsonl` files for event names, turn ids, times, the session id and its folder; lines that hold message text are skipped past and never stored, logged or shown. It never opens `auth.json`, the history or the configuration, and it writes nothing under `~/.codex`.

## Known limits

- The binary you build is ad hoc signed by default. It is not notarized and the hardened runtime is not enabled. `scripts/build-app.sh` can sign with a Developer ID, the hardened runtime and notarization when `CODESIGN_IDENTITY` and `NOTARIZE` are set, but that path has never been run. Build it yourself and read the code; no prebuilt binary has been published yet.
- The assumption that `disablesleep` can outlive a reboot has not been tested on a real machine. If it cannot, the boot-reset daemon is harmless and unneeded.
- Claude Code's and Codex's file formats are not a contract, and an agent watched by its process is judged by its CPU only. A forged or corrupted session file can make the app believe agents are working (it then keeps the Mac awake) or not working (an armed shutdown could start earlier than you expect). An attacker who can write those files already runs as you and has the rule's power directly. An armed shutdown that starts early is still a request that apps can refuse, or a sleep.
- The battery and heat guards stay on when the scan of the agents is stuck. Each tick waits at most 10 seconds for that scan; after that the tick goes on without it, the end action waits, and the guards run on fresh readings. For at most 10 minutes the holds follow the last scan that answered; after that nothing is held for agents. The battery floor accepts 5 to 95 %.
- A frozen app cannot release its own hold, so the watchdog does it: it resets `SleepDisabled` when the app has quit, or when the heartbeat file has not been touched for 3 minutes. A frozen app's lid-closed hold therefore ends about 3 minutes after its last tick. This was tested only with a stand-in for `sudo`, never against a really frozen app.
- The lock on lid close depends on a private function and its fallback is only as good as the Mac's "require password" setting. Both real paths are manual checks; no automated test and no review run ever locks the real screen.
- The automated tests use fakes and dry-run mode. The real administrator prompt, the real lid test and the real shutdown are manual checks, listed in [docs/TESTING.md](docs/TESTING.md).

## Removing everything

```sh
scripts/uninstall.sh                   # everything, including the sudoers rule and the daemon (one administrator dialog)
scripts/uninstall.sh --keep-privilege  # leave the sudoers rule and the daemon in place
scripts/uninstall.sh --purge           # also delete the log and the settings
```

The script quits the app, which resets `SleepDisabled` if it owns it. It then runs the installed app once with `--uninstall-cleanup`, which resets anything still owned and removes `/etc/sudoers.d/lasttrack` and the daemon through the same kind of administrator dialog. Finally it removes the bundle, the login item, the command-line link and the skill link. The script itself never calls `sudo`.

By hand, if the app is already gone:

```sh
launchctl bootout "gui/$(id -u)/dev.lasttrack.app"    # quits the app, which gives SleepDisabled back
pkill -TERM -x LastTrackApp                           # in case it was started another way
sudo pmset -a disablesleep 0
sudo rm -f /etc/sudoers.d/lasttrack /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist
rm -rf ~/Applications/Last\ Track.app ~/Library/LaunchAgents/dev.lasttrack.app.plist \
       ~/.local/bin/lasttrack ~/.claude/skills/lasttrack \
       ~/Library/Application\ Support/LastTrack ~/Library/Logs/LastTrack
defaults delete dev.lasttrack.app
```

Also remove the Automation entry in System Settings > Privacy & Security > Automation if you want the permission gone.
