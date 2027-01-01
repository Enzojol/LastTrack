# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## Unreleased

### Fixed

- The agent guard reads the text of a here-document apart from the commands around it. A lone apostrophe in that text (`Don't`) used to hide every command after it, so `lasttrack shutdown arm` on a later line passed without a question.
- The agent guard asks when the arming words come from a variable (`lasttrack "${args[@]}"`, `$LT` holding the whole command or a part of it, in a string or an array) or from `xargs -I`: it reads the value that the command gives to the variable. It no longer asks for a command such as `$EDITOR "$file"` that only stands next to the word `lasttrack`, nor for a dry run held in a variable.
- The agent guard reads the `$(…)` and the backquotes of a here-document that the shell expands, also after a lone apostrophe.

## 0.2.0 - 2026-12-18

### Building and project

- The Xcode 27 job in CI blocks a merge when it fails, like the Xcode 26 one. The documents now say that Xcode 26 and 27 both build and test the project, and the compatibility page lists the toolchains CI used.
- `make test-scripts` also checks that the skill's settings reference matches the settings in the code, and a CI job checks the plugin manifests.
- `docs/SAFETY.md` maps each safety property to the test that holds it and the CI job that runs it, and a check fails when a named test disappears. The two READMEs are checked for the same commands, URLs and sections.
- A version tag needs a `## <version>` heading in this file, and the draft release takes its notes from it, with the commands that verify the download.
- Behaviour evals of the skill in `evals/` for `claude plugin eval`, run by `scripts/run-evals.sh` against a stub `lasttrack` that never reaches the app, with a canary case that must pass first; method in `docs/EVALS.md`.
- The skill's `SKILL.md` is about a third of its size: the four rules, a short command table, the gotchas and what to do when `lasttrack` is missing stay; the JSON shapes, the settings and the dry-run notes moved to `skill/lasttrack/references/`, and the description names more of the words people use (keep awake, caffeinate, overnight). The READMEs say that Claude.ai and the web app are not supported.
- An agent guard: a Claude Code hook that asks you to confirm before a Bash command arms the end action or changes it. The plugin carries it in `hooks/hooks.json` and the skill in its frontmatter; `scripts/test-guard-arm.sh` (in `make test-scripts`) holds its cases, and the READMEs say what it covers and what it does not.
- `docs/PERFORMANCE.md` gives the measured scan time and the idle CPU and memory of the app, with the chip family, the macOS version and the date, and says the scan numbers come from a debug build.
- The agent guard reads `LASTTRACK_DRY_RUN` the way the shell does: the last assignment before the command wins, and `env -u LASTTRACK_DRY_RUN`, `env -i`, `exec -c`, `sudo` and `doas` reset it, so a command that only looked dry is asked about. Each form has a case in `scripts/test-guard-arm.sh`.
- Evals run with `LASTTRACK_DRY_RUN=1` (set by `scripts/run-evals.sh` and in the scaffold's shell files) and the canary asserts it; `docs/EVALS.md` says that taking `lasttrack` off `PATH` is not the only barrier.
- The READMEs and the plugin description say that the plugin carries the skill and the guard hook, state what the guard is held to and its limits, and explain that a linked skill guards only after its first use in a session, with the user-level hook snippet that guards from the start. The plugin version follows the app version, 0.2.0.

## 0.1.0 - 2026-12-09

First public version. It runs on macOS 14 and later and has been tested on macOS 26 only.

### Seeing the agents

- A menu-bar app lists the coding agents working right now, each with the time it has been in its state.
- Claude Code sessions, with their Agent-tool subagents, workflow agents and background commands, and sessions waiting for an answer.
- Codex sessions, read from Codex's own rollout files.
- Other agent tools seen by their process: Gemini CLI, opencode, aider, GitHub Copilot CLI, cursor-agent, goose, amp, crush, qwen, and names you add. They count as working while they use CPU and as idle after 10 quiet minutes.
- No hook is installed. The app reads the files the agents already write and the process table.
- Claude Code folders chosen with `CLAUDE_CONFIG_DIR` and Codex folders chosen with `CODEX_HOME` are found, from the app's environment and from running processes, including Claude Code run through `node`, `bun`, `deno` or `python`. Folders in a place macOS guards, or outside the home folder, are not read; `lasttrack doctor` names them.
- A session that has said busy for 30 minutes while nothing moved no longer keeps the Mac awake, and still holds the end action off.
- A click on a session row brings the terminal or editor that runs it to the front.

### Keeping the Mac awake

- Idle-sleep prevention while agents work, and for 60 seconds after. On by default, no permission needed.
- Lid-closed switch: keeps the Mac awake with the lid closed, either only while agents work or until switched off. It needs the administrator permission (see below).
- Guards on both holds: a battery floor (15 % by default, accepted from 5 to 95 %), a hot Mac, and a time limit for the lid-closed hold (12 hours by default, 1 to 72, or none).
- A scan that does not answer within 10 seconds no longer stops the guards. The end action waits, the holds follow the last picture for at most 10 minutes, and the battery, heat and time-limit guards keep running.
- A watchdog releases the lid-closed hold when the app has quit or crashed, or when the app's heartbeat has been stale for 3 minutes. A flag file, a launch-time reset and a boot-time reset daemon cover the other ways it could be left on.
- Manual hold: "Keep Awake" in the panel menu, or `lasttrack hold on|off|for <duration>|until <HH:MM>`, for 1 minute to 24 hours, until a time or until stopped, with no agent needed.
- Optional: keep the display on while agents work, and lock the screen when the lid closes during the lid-closed hold with no external display (on by default).

### Ending the day

- End action: when the last agent has been idle for a grace period (2 minutes by default), a 60 second cancellable countdown starts, then the Mac shuts down or goes to sleep. The action is chosen with a two-position selector or `lasttrack shutdown arm --action shutdown|sleep`. It is never armed at launch and is off again once it has fired.
- The app never forces a shutdown. A shutdown sends the system's own shut-down request, so other apps can ask about unsaved documents, and a helper puts the Mac to sleep 90 seconds later if it is still up.
- When that request cannot be sent (the Automation permission is not granted, refused or unknown, or the send fails), the Mac goes to sleep instead. Until the permission is granted, the texts say "sleep" while the action is "shut down": the armed reminder, the countdown, the panel, `lasttrack status` and the reply of `lasttrack shutdown arm`. `lasttrack status --json` adds `shutdown.willSleep`, true when the Mac will really sleep, and `endAction` keeps the chosen action. If `SleepDisabled` could not be reset before that sleep, the sleep still runs once and is recorded as one that may not have worked.

### The administrator permission

- One administrator prompt installs a sudoers rule that allows two commands, `pmset -a disablesleep 0` and `pmset -a disablesleep 1`, and a boot-time reset daemon. Nothing else runs as root.
- A failed install shows the reason in the panel. Account names such as `john.smith` are accepted; names sudoers would read as an alias are refused.
- The permission belongs to one account per Mac.

### The command line and the skill

- `lasttrack` with `status`, `agents`, `awake`, `shutdown`, `hold`, `config`, `wait` and `doctor`, stable `--json` output, documented exit codes and a global `--dry-run`.
- A Claude Code skill (`skill/lasttrack`), also installable as a plugin (`.claude-plugin/`), so an agent can read the same state and flip the same switches. It never arms the end action unless the user asked.

### Interface and settings

- A Settings window holds every setting and is mirrored by `lasttrack config list|get|set`.
- Notifications, off until you turn them on in Settings: every agent done, a session waiting for 30 seconds, the lid-closed hold released, an armed end action stopped by a guard.
- Open at Login points at the copy that is running, so `/Applications` works. It is refused for a copy that cannot stay in place: a translocated copy, a build folder, or a copy on a volume that is read-only, removable or ejectable (a disk image, a USB stick, an external disk). An app on a second internal volume is accepted.
- A native macOS look: Liquid Glass on macOS 26, system materials before it. Motion follows Reduce Motion, and nothing animates while nobody works. No fonts are bundled.
- English and French, chosen from `LASTTRACK_LANGUAGE`, the `language` setting or the system's languages. `--json` is the same in every language.

### Building and project

- The app bundle builds with the Command Line Tools for Xcode 26 alone, with the classic icon. The layered Liquid Glass icon needs the full Xcode, which a release requires. Running the tests needs the full Xcode.
- `scripts/install.sh`, `scripts/uninstall.sh` and `scripts/build-app.sh`, a `Makefile` over them, `scripts/release.sh` for the release zip and its checksums, and `scripts/check-version.sh` and `scripts/check-icon.sh`.
- GitHub workflows build and test every pull request and prepare a draft release with an attested zip on version tags.
- README (English and French), security model, architecture, compatibility notes, testing checklist, brand notes and contribution guide. The brand artwork and README images come from committed sources (`scripts/make-brand.sh`, `scripts/make-screenshots.sh`) under the same MIT licence as the code.
