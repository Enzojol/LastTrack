Read when changing or reading a Last Track setting with `lasttrack config`.

# Settings

`lasttrack config list` prints every setting by section, with the key to use in `config get` and `config set`. The keys, with their values:

| Key | Values |
|---|---|
| `endAction` | `shutdown` (default) or `sleep` |
| `grace` | seconds, 0 to 3600 (default 120) |
| `batteryFloor` | percent, 5 to 95 (default 15); anything under 5 is refused |
| `waitingPatience` | seconds, 0 to 86400 (default 600) |
| `lidHoldCapHours` | hours, 1 to 72, or 0 for no limit (default 12): a continuous lid-closed hold longer than this is released with the state `releasedTimeLimit` |
| `keepAwakeWhileWorking`, `keepDisplayOn`, `lockOnLidClose`, `countdownSound` | `on` or `off` (also `true`/`false`, `yes`/`no`, `1`/`0`) |
| `notifications` | `on` or `off`. The CLI never asks macOS for permission: only the Settings window does (`doctor` shows the state). Until it has been asked there, `config set notifications on` is refused (exit 3): tell the user to turn notifications on in Settings |
| `notifyAllDone`, `notifyWaiting`, `notifyLidReleased`, `notifyEndActionCancelled`, `notificationsHideNames` | `on` or `off` |
| `customAgentNames` | command names to watch by their process, comma-separated (up to 16); an empty string clears the list |
| `extraClaudeRoots` | Claude Code folders used with `CLAUDE_CONFIG_DIR`, comma-separated absolute or `~/` paths (up to 7); an empty string clears the list |
| `language` | `system`, `en` or `fr` |

The lid-closed switch, its scope and the idle-sleep prevention keep their own commands (`awake ...`). A value that is not valid exits 2 before the app is contacted, with the rule on stderr. `config set` while a countdown runs refuses a change of `endAction` (exit 3). `config set` always needs the app; `list` and `get` do not. An app older than the client does not know `config`: `list` and `get` then read the settings file too (`app` is `notRunning`), while `set` exits 2.

`config list --json`: `{"app":"running","schema":1,"settings":{"endAction":"shutdown","grace":120,...}}` with every key present (`app` is `notRunning` when read from the settings file). Numbers are numbers, switches booleans, lists arrays of strings.

## Machine-readable ranges

`scripts/check-skill.sh` compares this block with the constants in `Sources/LastTrackCore/Settings.swift` and the key list in `Sources/LastTrackCore/Config.swift`. Change the Swift constants and this block together.

```text
keys endAction grace batteryFloor waitingPatience lidHoldCapHours keepAwakeWhileWorking keepDisplayOn lockOnLidClose countdownSound notifications notifyAllDone notifyWaiting notifyLidReleased notifyEndActionCancelled notificationsHideNames customAgentNames extraClaudeRoots language
range grace 0 3600 default 120
range batteryFloor 5 95 default 15
range waitingPatience 0 86400 default 600
range lidHoldCapHours 0 72 default 12
max customAgentNames 16
max extraClaudeRoots 7
```
