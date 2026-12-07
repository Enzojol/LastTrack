# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## 0.1.0 - unreleased

First public version. The date is set when the version is tagged.

### Added

- Menu-bar app for macOS 14 and later (tested on macOS 26 only) that lists the coding agents working right now: Claude Code sessions with their Agent-tool subagents, workflow agents and background commands, Codex sessions, other agent tools, and sessions waiting for an answer, each with the time it has been in that state. No hook is installed; the app reads the files Claude Code and Codex already write and the process table.
- Idle-sleep prevention while agents work (and for 60 s after), on by default, no permission needed.
- Lid-closed switch: keeps the Mac awake with the lid closed, either only while agents work or until switched off. Releases below a battery floor (15 % by default) and when the Mac runs hot.
- Shutdown-when-done switch: after the last agent has been idle for a grace period (2 minutes by default) a 60 second cancellable countdown starts, then the Mac is asked to shut down. Never armed at launch.
- One administrator prompt that installs a three-command sudoers rule and a boot-time reset daemon. Nothing else runs as root.
- Crash safety for the lid-closed hold: ownership flag files, a per-hold watchdog, a launch-time reconcile, and the boot-reset daemon.
- `lasttrack` command-line client with `status`, `agents`, `awake`, `shutdown`, `wait` and `doctor`, stable `--json` output, documented exit codes, and a global `--dry-run`.
- Claude Code skill (`skill/lasttrack`) so an agent can read the same state and flip the same switches.
- Codex sessions, read from Codex's own rollout files with no hook: a session with an open turn works while its file grows or its process uses CPU.
- Other agent tools (Gemini CLI, opencode, aider, GitHub Copilot CLI, cursor-agent, goose, amp, crush, qwen, and names you add) watched by their process: working while it uses CPU, idle after 10 quiet minutes.
- Claude Code sessions started with `CLAUDE_CONFIG_DIR`, or in folders you add, are found too; rows show their folder when more than one is in use.
- A session that has said busy for 30 minutes while nothing moved (no CPU, no transcript growth) no longer keeps the Mac awake; it still holds the end action off.
- End action: the switch can put the Mac to sleep instead of shutting it down, chosen with a two-position selector beside it (locked during the countdown) or `lasttrack shutdown arm --action sleep`. Same arming rules, grace, countdown and cancel paths; no Automation dialog; off again once it has fired.
- Manual hold: "Keep Awake" in the panel menu, or `lasttrack hold on|off|for <duration>|until <HH:MM>`, keeps the Mac awake with no agent for 1 to 8 hours, until a time, or until stopped. It counts as work for the idle and lid-closed holds and for an armed end action, and is gone after a relaunch.
- Lid-closed time limit: a continuous lid-closed hold is released after 12 hours (1 to 72, or no limit).
- Notifications, off until you turn them on in Settings: every agent done, a session waiting for 30 seconds, the lid-closed hold released, an armed end action stopped by a guard; one switch each and a way to hide session names. A quiet line in the panel offers them until turned on or dismissed.
- A click on a session row brings the terminal or editor that runs it to the front; the row's tooltip shows the project folder, and rows carry their tool once more than one tool is present.
- Keep the display on while agents work (off by default), and lock the screen when the lid closes during the lid-closed hold with no external display (on by default).
- A Settings window, a grouped form in a standard titled window, holding every setting, mirrored by `lasttrack config list|get|set`; a change takes effect on the next tick.
- The skill can be installed as a Claude Code plugin from the repository (`.claude-plugin/`).
- A native macOS look: on macOS 26 the menu-bar panel sits on the system's Liquid Glass, set in SF Pro with SF Symbols, system switches and a segmented Shut Down / Sleep picker; before macOS 26 the same layout uses system materials. Agents are plain rows with a green dot while working and orange pause bars while waiting, and orange means caution (armed, countdown, waiting, warnings). The countdown is a dark glass alert with a large numeral, a thin orange bar that drains and a full-width Cancel button. With nobody at work the panel says so and how to start. Menu-bar glyphs for idle, working, waiting, lid held, armed and countdown. Motion follows Reduce Motion, and nothing animates while nobody works. No fonts are bundled.
- App icon (three rising bars, the last one orange, as a layered Liquid Glass document with a classic drawing for earlier systems), a wordmark outlined in Inter semibold, a README banner and a social preview (an indigo field with a frosted-glass card), all drawn from committed sources by `scripts/make-brand.sh`; colours, construction and licence in `docs/brand`. The artwork is under the same MIT licence as the code.
- README screenshots, the countdown alert and a short looping animation, captured on screen from the built app with its real glass and sample data (`scripts/make-screenshots.sh`, `make screenshots`); off-screen review renders (`--render-review`) are kept for checking the interface.
- Interface and client in English and French, chosen from `LASTTRACK_LANGUAGE`, the `language` defaults key or the system's preferred languages. `--json` output is the same in every language.
- `scripts/install.sh`, `scripts/uninstall.sh` and `scripts/build-app.sh`, a `Makefile` over them, `scripts/release.sh` for the release zip and its checksums, and `scripts/check-version.sh` to keep the bundle and the CLI on the source version.
- GitHub workflows: build and test on every pull request, and a draft release with an attested zip on version tags (the draft stays private until published; the attestation is recorded publicly when the tag is pushed).
- Documentation: README (English and French), security model, architecture, compatibility notes, testing checklist, brand notes and contribution guide.
