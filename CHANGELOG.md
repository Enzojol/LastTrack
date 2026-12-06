# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## 0.1.0 - unreleased

First public version. The date is set when the version is tagged.

### Added

- Menu-bar app for macOS 26 that lists the Claude Code agents working right now: working sessions, the Agent-tool subagents and workflow agents running under them, background commands, and sessions waiting for an answer, each with the time it has been in that state. No hook is installed; the app reads the files Claude Code already writes under `~/.claude`.
- Idle-sleep prevention while agents work (and for 60 s after), on by default, no permission needed.
- Lid-closed switch: keeps the Mac awake with the lid closed, either only while agents work or until switched off. Releases below a battery floor (15 % by default) and when the Mac runs hot.
- Shutdown-when-done switch: after the last agent has been idle for a grace period (2 minutes by default) a 60 second cancellable countdown starts, then the Mac is asked to shut down. Never armed at launch.
- One administrator prompt that installs a three-command sudoers rule and a boot-time reset daemon. Nothing else runs as root.
- Crash safety for the lid-closed hold: ownership flag files, a per-hold watchdog, a launch-time reconcile, and the boot-reset daemon.
- `agentwake` command-line client with `status`, `agents`, `awake`, `shutdown`, `wait` and `doctor`, stable `--json` output, documented exit codes, and a global `--dry-run`.
- Claude Code skill (`skill/agentwake`) so an agent can read the same state and flip the same switches.
- `scripts/install.sh`, `scripts/uninstall.sh` and `scripts/build-app.sh`.
- Documentation: README (English and French), security model, architecture, compatibility notes, testing checklist and contribution guide.
