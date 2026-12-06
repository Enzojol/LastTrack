# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## 0.1.0 - unreleased

First public version. The date is set when the version is tagged.

### Added

- Menu-bar app for macOS 14 and later (tested on macOS 26 only) that lists the Claude Code agents working right now: working sessions, the Agent-tool subagents and workflow agents running under them, background commands, and sessions waiting for an answer, each with the time it has been in that state. No hook is installed; the app reads the files Claude Code already writes under `~/.claude`.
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
- The popover is drawn as the front panel of a mid-2000s mini hi-fi: the agents at work as tracks on a blue-green vacuum-fluorescent display with seven-segment times and lit legends, slide switches with pilot lamps, an aluminium plate in Light and graphite in Dark, an amber countdown panel with a draining sixty-step rule and a full-width Cancel key, and menu-bar glyphs for idle, working, waiting, lid held, armed and countdown. With nobody at work the display idles on ghost dashes, says whether the Mac can sleep, and how to get a track playing. Motion follows Reduce Motion, and nothing animates while nobody works. Fonts: Doto, Barlow Semi Condensed and Michroma, under the SIL Open Font License 1.1.
- App icon, a wordmark, a README banner and a social preview, all drawn from committed sources by `scripts/make-brand.sh`; colours, faces, construction and licence in `docs/brand`. The artwork is under the same MIT licence as the code.
- README screenshots, the countdown panel and a short looping animation rendered by the app itself from sample data (`scripts/make-screenshots.sh`, `make screenshots`).
- Interface and client in English and French, chosen from `LASTTRACK_LANGUAGE`, the `language` defaults key or the system's preferred languages. `--json` output is the same in every language.
- `scripts/install.sh`, `scripts/uninstall.sh` and `scripts/build-app.sh`, a `Makefile` over them, `scripts/release.sh` for the release zip and its checksums, and `scripts/check-version.sh` to keep the bundle and the CLI on the source version.
- GitHub workflows: build and test on every pull request, and a draft release with an attested zip on version tags (the draft stays private until published; the attestation is recorded publicly when the tag is pushed).
- Documentation: README (English and French), security model, architecture, compatibility notes, testing checklist, brand notes and contribution guide.
