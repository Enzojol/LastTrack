# Contributing

Thank you for looking. This project touches power settings, a sudoers rule and the shutdown of a real machine, so it asks for more care than most menu-bar apps. The rules below are short and exist for that reason.

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security problems go through [SECURITY.md](SECURITY.md), not through issues.

## Build and test

Requirements: macOS 26, a Swift 6 toolchain (developed with Swift 6.3), Claude Code if you want real data to look at.

```sh
swift build            # debug build of everything
swift test             # the whole test suite
scripts/build-app.sh   # release build, assembles build/AgentWake.app (ad hoc signed)
```

The tests run with fakes. They never write a power setting and never send a shutdown, restart, logout or sleep event, and your change must keep it that way. A few tests start harmless local processes (`sh`, `sleep`, `osascript` with a pure computation); they never touch the real system state. See [docs/TESTING.md](docs/TESTING.md) for the opt-in live scan and the manual checks.

`scripts/install.sh` installs the app for your user. If you develop with the installed app running, use a dry-run instance (below) so your tests never reach it.

## Dry-run rules

**Never test switching against a real instance.** Anything that changes a switch (`awake on`, `shutdown arm`, ...) can hold your Mac awake, or shut it down. Test it against a dry-run instance, which logs what it would have done and does nothing.

```sh
swift build
export AGENTWAKE_SUPPORT_DIR=/tmp/aw AGENTWAKE_CLAUDE_ROOT=/tmp/aw-claude   # keep the path short: a Unix socket path holds 103 bytes
mkdir -p "$AGENTWAKE_SUPPORT_DIR" "$AGENTWAKE_CLAUDE_ROOT/sessions"
.build/debug/AgentWakeApp --dry-run &                                      # note the pid
.build/debug/agentwake --dry-run status
.build/debug/agentwake --dry-run awake on
.build/debug/agentwake --dry-run shutdown arm --grace 10
cat "$AGENTWAKE_SUPPORT_DIR/agentwake-dry-run.log"                         # every action it would have taken
kill -TERM <pid>                                                           # stop that instance only
```

What to know:

- `--dry-run` on the app, or `AGENTWAKE_DRY_RUN=1`, turns every system action (pmset writes, the idle assertion, the shutdown tiers, the login-item file, the sudoers install) into a log line.
- A dry-run instance has its own socket, lock, flag names, settings and log, so it runs next to the installed app without answering for it. `AGENTWAKE_CLAUDE_ROOT` and `AGENTWAKE_SUPPORT_DIR` are honoured in dry run only.
- `agentwake --dry-run ...` talks only to the dry-run socket. It never starts the installed app, and it exits 1 when no dry-run instance answers. Its switching requests are marked, and a real instance refuses them.
- To stop a dry-run instance, signal its pid. Do not run `pkill -x AgentWakeApp`: it would also stop the installed app.
- Read-only commands (`status`, `agents`, `doctor`, `wait`) are safe against the installed app.
- Do not run `sudo`, write a power setting, send a shutdown or sleep event, script System Events or the login window, or trigger an administrator prompt from a test, a script or a review. Those checks are manual and listed in [docs/TESTING.md](docs/TESTING.md).

## Module map

Details in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Module | Holds |
|---|---|
| `AgentWakeCore` | Models, settings, paths, the control protocol, the seam protocols |
| `AgentWakeScan` | Reads `~/.claude` into a snapshot |
| `AgentWakePolicy` | The pure decision state machine |
| `AgentWakePower` | pmset, the idle assertion, battery and thermal readings, the shutdown tiers, the sudoers rule |
| `AgentWakeControl` | Unix socket server and client, the CLI's parser and output |
| `AgentWakeUI` | SwiftUI views, driven by a plain state value |
| `AgentWakeApp` | The menu-bar app and the tick loop |
| `agentwake` | The command-line client |

The rules of the design: the policy is pure (no clock, no I/O); everything that touches the system sits behind a protocol in `AgentWakeCore/Seams.swift` and has a fake or dry-run implementation; every external command and fixed script is defined in one place (`AgentWakePower/PowerCommands.swift`) so tests can pin it. Please keep to that.

## Adding a language

The text people see is kept in one string table, apart from the logic. See Sources for the string table. In general:

1. Find the string table in Sources and add your language next to the existing ones, with an entry for every key.
2. Keep placeholders and punctuation rules identical to the source language.
3. Do not translate machine-readable output: JSON keys, state codes and exit codes are a stable contract.
4. Run `swift test`, then render the popover from sample data with `.build/debug/AgentWakeApp --render-preview /tmp/popover.png` and check that nothing is cut off in your language.
5. If you can, translate the README as well; `README.fr.md` is the model, and it should be linked from the top of `README.md`.

Mention in the pull request who reviewed the translation, if it was not you.

## Commit style

- Plain, imperative English, one change per commit, a subject line that says what changes and, in the body when it is not obvious, why.
- No co-author trailers, no session or conversation links, and no mention of the tools you used to write the change.
- No personal names, email addresses or home-folder paths in code, comments, tests, fixtures or docs.
- Use the constants in `AgentWakeCore` (for example `AgentWakeVersion` and `AgentWakePaths`) wherever code needs the app's name, identifier or file locations. The project name may change, and nothing should have to be hunted down.
- Comments say why, not what. Code, comments, commit messages and docs are in English.
- Add or update tests with the change, and a line in [CHANGELOG.md](CHANGELOG.md) for anything a user would notice.

## What needs a discussion first

Open an issue and agree on the approach before writing code for any of these:

- Anything that runs a command with elevated rights, or changes the sudoers rule, the boot-reset daemon or what the administrator prompt does.
- Any network access at all. The app has none, on purpose.
- Anything that changes the shutdown path or the safety chain (ownership flags, the watchdog, the boot reset, the guards), or makes a switch default to on.
- Support for another agent. It is on the roadmap, but each agent needs its own look at what signal is available without installing hooks, and how it fails.
- A new dependency. The package has none.
- Changes to the CLI's JSON shape or exit codes (`"schema": 1`), which agents parse.
- Changes to what is read under `~/.claude`.

Typo fixes, documentation, tests, translations and bug fixes with a test do not need a prior discussion.

## Pull requests

Keep them small and focused. The template asks for what changed, how you tested it (dry-run, never against a real instance), and whether it touches anything in the list above. A maintainer may ask for a change to be split.
