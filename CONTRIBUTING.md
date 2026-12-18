# Contributing

Thank you for looking. This project touches power settings, a sudoers rule and the shutdown of a real machine, so it asks for more care than most menu-bar apps. The rules below are short and exist for that reason.

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security problems go through [SECURITY.md](SECURITY.md), not through issues.

## Build and test

Requirements:

- To build the app and the `lasttrack` client: the Command Line Tools for Xcode 26 or 27 (`xcode-select --install`) or the full Xcode 26 or 27 (both built and tested in CI). They give the macOS 26 SDK or newer and Swift 6 (developed with Swift 6.3). Without the full Xcode the bundle gets the classic icon only, because the layered Liquid Glass icon is compiled by `actool`, which ships only with Xcode; `scripts/build-app.sh` says so on stderr and the app is otherwise the same.
- To run the tests (`swift test`): the full Xcode 26 or 27. The test framework is not in the Command Line Tools.
- To make a release: the full Xcode 26 or 27, because a release must carry the layered icon.
- Claude Code, if you want real data to look at.

The app itself runs on macOS 14 and later. A few views use newer SwiftUI behind `#available` checks; keep it that way, so that macOS 26 keeps its look and older systems still build and run.

```sh
swift build            # debug build of everything
swift test             # the whole test suite
scripts/build-app.sh   # release build, assembles build/Last Track.app (ad hoc signed)
```

The `Makefile` wraps the same commands and the other scripts; `make help` lists them:

| Target | Runs |
|---|---|
| `make build` | `swift build` |
| `make test` | `swift test` |
| `make app` | `scripts/build-app.sh` (`CODESIGN_IDENTITY` and `NOTARIZE` are read from the environment, see the script header) |
| `make preview` | `scripts/preview.sh`: renders the popover from sample data to `build/preview.png` |
| `make screenshots` | `scripts/make-screenshots.sh`: captures the README screenshots and the animation from the built app on screen into `docs/images` (needs `make app`, python3 with Pillow, a screen and Screen Recording permission for the terminal) |
| `make check-version` | `scripts/check-version.sh`: fails when the bundle or the CLI disagree with the version in the source |
| `make test-scripts` | `scripts/test-check-icon.sh`, `scripts/check-skill.sh` (the skill's settings reference against the Swift constants), `scripts/check-manifests.sh` (the plugin manifests), `scripts/release-notes.sh` (the draft release's body) `scripts/check-safety-doc.sh` (the tests named in `docs/SAFETY.md` exist), `scripts/check-readme-parity.sh`, `scripts/test-evals.sh` (the eval cases, their scaffolds and the stub CLI, without any model call), `scripts/test-guard-arm.sh` (the agent guard hook against sample commands, and its two wirings) and the tests of those scripts; needs no build and no Xcode |
| `make release-zip` | `scripts/release.sh`: `dist/LastTrack-<version>.zip` and `dist/SHA256SUMS`; never tags or uploads |
| `make install`, `make uninstall` | `scripts/install.sh`, `scripts/uninstall.sh`, with flags passed as `ARGS=...` |
| `make clean` | removes `build/`, `dist/` and `.build/` |

`scripts/make-brand.sh` redraws the icon, the wordmark, the README banner and the social preview from the sources in `Assets/src`. It is optional: the results are committed, and you only need it if you change the brand artwork. It needs Google Chrome (in `/Applications`, or set `CHROME`), python3 and, the first time, network access to install two pinned Python packages into `build/brand-venv`. It touches nothing outside the repository.

The version lives in one place, `LastTrackVersion.current` in `Sources/LastTrackCore/Basics.swift`; the scripts read it from there, and the minimum macOS from `Package.swift`.

The tests run with fakes. They never write a power setting and never send a shutdown, restart, logout or sleep event, and your change must keep it that way. A few tests start harmless local processes (`sh`, `sleep`, `osascript` with a pure computation); they never touch the real system state. See [docs/TESTING.md](docs/TESTING.md) for the opt-in live scan and the manual checks.

`scripts/install.sh` installs the app for your user. If you develop with the installed app running, use a dry-run instance (below) so your tests never reach it.

## Dry-run rules

**Never test switching against a real instance.** Anything that changes a switch (`awake on`, `shutdown arm`, ...) can hold your Mac awake, or shut it down. Test it against a dry-run instance, which logs what it would have done and does nothing.

```sh
swift build
export LASTTRACK_SUPPORT_DIR=/tmp/lt LASTTRACK_CLAUDE_ROOT=/tmp/lt-claude   # keep the path short: a Unix socket path holds 103 bytes
mkdir -p "$LASTTRACK_SUPPORT_DIR" "$LASTTRACK_CLAUDE_ROOT/sessions"
.build/debug/LastTrackApp --dry-run &                                      # note the pid
.build/debug/lasttrack --dry-run status
.build/debug/lasttrack --dry-run awake on
.build/debug/lasttrack --dry-run shutdown arm --grace 10
cat "$LASTTRACK_SUPPORT_DIR/lasttrack-dry-run.log"                         # every action it would have taken
kill -TERM <pid>                                                           # stop that instance only
```

What to know:

- `--dry-run` on the app, or `LASTTRACK_DRY_RUN=1`, turns every system action (pmset writes, the idle assertion, the shutdown steps, the login-item file, the sudoers install) into a log line.
- A dry-run instance has its own socket, lock, flag names, settings and log, so it runs next to the installed app without answering for it. `LASTTRACK_CLAUDE_ROOT`, `LASTTRACK_CODEX_ROOT` and `LASTTRACK_SUPPORT_DIR` are honoured in dry run only, and so is a `simulated-power.json` file in the support folder that stands in for the lid, battery and heat readings ([docs/TESTING.md](docs/TESTING.md) shows both).
- `lasttrack --dry-run ...` talks only to the dry-run socket. It never starts the installed app, and it exits 1 when no dry-run instance answers. Its switching requests are marked, and a real instance refuses them.
- To stop a dry-run instance, signal its pid. Do not run `pkill -x LastTrackApp`: it would also stop the installed app.
- Read-only commands (`status`, `agents`, `doctor`, `wait`) are safe against the installed app.
- Do not run `sudo`, write a power setting, send a shutdown or sleep event, script System Events or the login window, or trigger an administrator prompt from a test, a script or a review. Those checks are manual and listed in [docs/TESTING.md](docs/TESTING.md).

## Module map

Details in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Module | Holds |
|---|---|
| `LastTrackCore` | Models, settings, paths, the control protocol, the seam protocols |
| `LastTrackScan` | Reads Claude Code's and Codex's files and the process table into a snapshot |
| `LastTrackPolicy` | The pure decision state machine |
| `LastTrackPower` | pmset, the idle assertion, battery and thermal readings, the shutdown steps, the sudoers rule |
| `LastTrackControl` | Unix socket server and client, the CLI's parser and output |
| `LastTrackUI` | SwiftUI views, driven by a plain state value |
| `LastTrackApp` | The menu-bar app and the tick loop |
| `lasttrack` | The command-line client |

The rules of the design: the policy is pure (no clock, no I/O); everything that touches the system sits behind a protocol in `LastTrackCore/Seams.swift` and has a fake or dry-run implementation; every external command and fixed script is defined in one place (`LastTrackPower/PowerCommands.swift`) so tests can pin it. Please keep to that.

## Adding a language

Every string people see, in the app and in the client, lives in `Sources/LastTrackCore/Localization/`, written as Swift code rather than `.strings` files (the app bundle carries no string resources; its only resource is the icon). `Localization.swift` is a protocol with one member per string, and each language is one struct that conforms to it: `English.swift` is the base, `French.swift` the second. The protocol has no default implementations, so a missing translation does not compile.

To add a language:

1. Copy `English.swift` to `<Language>.swift` in the same folder, rename the struct, and translate every member. Plural rules and typography belong in that file too; `French.swift` shows how (singular for 0 and 1, typographic apostrophes, no-break spaces).
2. In `Language.swift`, add a case to `Language` whose raw value is the ISO 639-1 code, and return your struct from `strings`. Nothing else needs to change: the language resolution, the CLI, the tests and the bundle's `CFBundleLocalizations` (written by `scripts/build-app.sh`) all follow the cases of `Language`.
3. Run `swift test`. `LocalizationTests` checks every language: it fails on a blank string, on a straight apostrophe, and on a string left identical to English (words that are the same in every language, such as command names, are listed in `everyConstantIsTranslated`; add yours there if a word really does not change).
4. Look at the result: `LASTTRACK_LANGUAGE=<code> make preview` renders the popover from sample data to `build/preview.png`, `swift run LastTrackApp --render-review <folder>` draws every popover state (among them the permission problem, the older rule, the Open at Login refusal and the sleep instead of shutdown), the countdown panel and the menu-bar glyphs in each language and appearance, and `LASTTRACK_LANGUAGE=<code> .build/debug/lasttrack --help` shows the client. Check that nothing is cut off.
5. Do not translate machine-readable output: JSON keys, state codes, exit codes and log lines are a stable contract, and `--json` replies stay in English.
6. If you can, translate the README as well; `README.fr.md` is the model, and it should be linked from the top of `README.md`. A change to `README.md` touches `README.fr.md` in the same commit: `scripts/check-readme-parity.sh` (part of `make test-scripts`) fails when the commands in the code blocks, the URLs or the number of sections differ.

Mention in the pull request who reviewed the translation, if it was not you.

## Releasing

`make release-zip` builds the app and writes `dist/LastTrack-<version>.zip` (for the architecture of the machine that builds it) and `dist/SHA256SUMS`. Pushing a tag `v<version>` that matches `LastTrackVersion.current`, and for which `CHANGELOG.md` has a `## <version>` heading, runs `.github/workflows/release.yml`, which tests and packs in a job with read-only permissions, then, in a separate job that holds the write permissions, attests the zip and opens a draft release whose notes are that changelog section plus the commands that verify the download; a maintainer publishes it by hand. The draft stays private until then, but the provenance attestation does not wait: in a public repository it is recorded in the public Sigstore transparency log (zip digest, repository, tag, workflow) as soon as the tag is pushed, so push a tag only for a build you mean to release. Without signing secrets the build is ad hoc signed. Pull requests and pushes to `main` run `.github/workflows/ci.yml`.

## Commit style

- Plain, imperative English, one change per commit, a subject line that says what changes and, in the body when it is not obvious, why.
- No co-author trailers, no session or conversation links, and no mention of the tools you used to write the change.
- No personal names, email addresses or home-folder paths in code, comments, tests, fixtures or docs.
- Use the constants in `LastTrackCore` (for example `LastTrackVersion` and `LastTrackPaths`) wherever code needs the app's name, identifier or file locations. The project name may change, and nothing should have to be hunted down.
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
- Changes to what is read under `~/.claude` or `~/.codex`, or from other processes.

Typo fixes, documentation, tests, translations and bug fixes with a test do not need a prior discussion.

## Pull requests

Keep them small and focused. The template asks for what changed, how you tested it (dry-run, never against a real instance), and whether it touches anything in the list above. A maintainer may ask for a change to be split.

Fork the repository, push a branch to your fork and open the pull request against `main`. CI (`.github/workflows/ci.yml`) runs on every pull request and builds, tests and checks the bundle on a hosted macOS 26 runner. For a first pull request from someone who has not contributed before, GitHub may hold the run until a maintainer approves it; that is a setting of GitHub, not a judgement of your change. A maintainer then reads the change, may ask for edits, and merges it once CI is green. Reviews are by volunteers, so it can take some days.
