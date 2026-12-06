## What changed and why

<!-- One or two sentences. Link the issue if there is one. -->

## How you tested it

- [ ] `swift build` and `swift test` pass
- [ ] Anything that changes a switch or the shutdown was tried against a dry-run instance, never against a real one
- [ ] I did not run `sudo`, write a power setting or send a shutdown or sleep event

## Does it touch any of these?

<!-- If yes, say where it was discussed first (see "What needs a discussion first" in CONTRIBUTING.md). -->

- [ ] Elevated rights: the sudoers rule, the boot-reset daemon, the administrator prompt
- [ ] The shutdown path or the safety chain
- [ ] Network access
- [ ] What is read under `~/.claude`
- [ ] The command-line JSON shape or exit codes
- [ ] None of the above

## Housekeeping

- [ ] Docs and `CHANGELOG.md` updated for anything a user would notice
- [ ] Commits are plain: no co-author trailer, no session link, no personal name, email or home path
