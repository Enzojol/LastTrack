# Compatibility with Claude Code and Codex

Last Track finds working agents by reading files that Claude Code and Codex already write, and other agent tools by their process. It installs no hook. The price of that choice is that it depends on file formats which their makers do not promise to keep. This page lists exactly what is read, what is known about its stability, and how the app behaves when a format changes.

## Version tested

| Component | Version |
|---|---|
| Claude Code | 2.1.337 |
| Codex | 0.169 and 0.173 alpha builds (rollout files written by the Codex desktop app) |
| macOS | 26.6.1 |
| Swift | 6.3 |

`lasttrack doctor` prints the Claude Code version it sees, taken from the `version` field of the newest session file. Other versions may work; a different file layout shows up as sessions the app does not recognize (see "When a format changes").

## What is read

Everything below is read-only. Unknown fields are ignored, a field of the wrong type counts as missing, and a file that cannot give the few fields the app needs is skipped. Nothing here is ever written.

### `~/.claude/sessions/<pid>.json`

One file per live Claude Code process. Only `*.json` is matched: the sibling `.key` files are never opened.

| Field | Used for |
|---|---|
| `pid` (falls back to the file name) | Which process the file belongs to |
| `sessionId` (required) | Joining with the transcript and subagent folders; merging files that share a session |
| `status` | `busy`, `idle` or `waiting`; any other value is "unknown" |
| `statusUpdatedAt` (epoch milliseconds) | How long the session has been in that state |
| `waitingFor` | The reason shown for a waiting session |
| `name`, `nameSource` | A readable name; a name chosen by a person beats the derived default |
| `cwd` | Fallback name (last path component) and where the project folder is |
| `procStart` | Guard against a reused pid: it must name the same start second as the kernel's record |
| `updatedAt`, `startedAt` | Fallbacks for the state's start time; `startedAt` also tells a child that belongs to an earlier process of a resumed session |
| `entrypoint` | Carried along into the status output |
| `version` | `lasttrack doctor` only |

A file is kept only if its process is alive and looks like Claude Code (the process name, an executable under `claude/versions/` or a bundled `claude-code/`, or an npm entry point), unless its `procStart` already proves the match. Files left by a crash, or whose pid is now another program, are dropped.

### `~/.claude/projects/*/<sessionId>.jsonl`

The session transcript. It is read incrementally (only bytes appended since the last scan, cached by file identity and size) and only to find two kinds of line:

- `{"type":"custom-title","customTitle":...}`, written when you rename a session;
- `{"type":"ai-title","aiTitle":...}`, the title Claude Code generates.

Lines longer than 16 KiB are never parsed for titles. The display name is the first of: your rename, a name a person gave, the generated title, the derived name, the last component of `cwd`. Titles are shown in the popover and in `lasttrack status`; they are not logged.

### Subagents and workflow agents

Under `~/.claude/projects/<project>/<sessionId>/`:

| Path | Fields | Used for |
|---|---|---|
| `subagents/agent-<id>.meta.json` | `agentType`, `description`, `finished`, `stoppedByUser` | A running Agent-tool subagent: neither finished nor stopped |
| `subagents/agent-<id>.jsonl` | modification time, size, first `timestamp` | Start time, and staleness |
| `subagents/workflows/wf_<run>/agent-<id>.meta.json` | `description`, `workflowPhase` | Label and phase of a workflow agent |
| `subagents/workflows/wf_<run>/journal.jsonl` | `type` (`started`, `result`, `failed`), `agentId`, `key`, `label`, `phase` | Which workflow agents have started and not finished |
| `workflows/wf_<run>.json` | existence only | The run is over |

A child is dropped when its transcript was last written before the session's process started (it belongs to an earlier process of a resumed session), or when it has been silent for 30 minutes while its session is not busy. While the session is busy it is kept, because a long build writes nothing for a while. The result lines in a journal carry an agent's output; only the routing fields are kept and the rest is dropped as soon as the line is parsed.

### Processes

From the process table of your own user: pids, parent pids and short names; CPU time (`proc_pid_rusage`, no root); whether a process is stopped (SIGSTOP or ^Z). The command line is read only for processes that are a live Claude Code session or one of its descendants, and is used only to look for the marker `/.claude/shell-snapshots/`, which identifies the shells Claude Code starts for background commands. A background command is "active" while its process tree used more than 2 seconds of CPU within a 5 minute window at some point in the last 30 minutes; a command under a session that is not busy and that has been quiet longer than that is "idle": it is still listed and still holds the shutdown off, but keeps nothing awake.

### Other Claude Code folders

A Claude Code process started with `CLAUDE_CONFIG_DIR` keeps its sessions in that folder. This is how Last Track finds them, and the behaviour is fixed:

- The variable is read from the environment of each live Claude Code process that no folder already accounts for (same-user process information, read once per process; no other variable is kept). The process can be the native `claude` binary, or Claude Code run through a script host: `node`, `bun`, `deno` or `python` running the `@anthropic-ai/claude-code` package, for example an npm install shown as `node .../@anthropic-ai/claude-code/...`.
- A folder found this way is read only if it lies in the home folder and outside the places macOS guards with a privacy prompt (`~/Desktop`, `~/Documents`, `~/Downloads`, iCloud Drive, `~/Library/CloudStorage`, `~/Library/Containers`, `~/Library/Group Containers`). Links are followed, so a link into one of those places is refused too. Otherwise `lasttrack doctor` names it ("Not read: ...") and its process is watched by CPU, so no prompt appears without the owner asking.
- Those folders, and the ones listed in the `extraClaudeRoots` setting (read wherever they are), are scanned with exactly the rules above, up to 8 folders with the default one. Their rows carry the folder's name once more than one folder is in use.
- A Claude process with no session file in any folder is watched by its process, as below.
- `CLAUDE_CONFIG_DIR` set only in a shell profile is found as well, because the variable is read from the running process and not from the app's own environment, which never sees the profile.

### Codex: `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`

Codex folders are read from three places, and this is fixed: `~/.codex`, the `CODEX_HOME` of the app's own environment when it is set, and the `CODEX_HOME` of each running Codex process (read from that process's environment, that one variable only). A `CODEX_HOME` exported in a shell profile is therefore found although the menu-bar app never sees that profile. A Codex process is recognized as in the table below: the native `codex` binary, or the `@openai/codex` package run by `node`, `bun`, `deno` or `python`.

A folder taken from a running process follows the rules of the Claude Code folders: it is read only when it lies in the home folder and outside the guarded places (links followed), and `lasttrack doctor` names a folder it left unread ("Not read: ..., a Codex folder ..."). The Codex that uses it is then watched by its CPU only. Two spellings of one folder (a trailing slash, `~`, a link) count once, and at most 8 Codex folders are scanned. A Codex process that names its own `CODEX_HOME` is matched only to session files in that folder. A folder beyond the limit of 8 is not named in doctor, as on the Claude Code side. In a dry run, `LASTTRACK_CODEX_ROOT` replaces both `~/.codex` and the environment's `CODEX_HOME`.

Only while a process named `codex` is running, and only the plain `.jsonl` files that process holds open (Codex keeps a session's file open while the session lives; the list of open files is same-user process information, read without privilege). A file no live codex holds open is an ended session and is not read. If a process's open files cannot be listed, the files written since it started are used instead. The compressed `.jsonl.zst` archives are skipped. Each file is read incrementally (bytes appended since the last scan, cached by inode and offset; a file that shrinks or is replaced is read again, and a partial last line waits for its end). From each line only the routing fields are kept:

| Line | Fields | Used for |
|---|---|---|
| `{"type":"session_meta","payload":{...}}` (first line) | `id`, `cwd`, `source` | The session id, the row's name (last component of `cwd`), and skipping subagent threads |
| `{"type":"event_msg","payload":{"type":"task_started",...}}` | `turn_id`, `timestamp` or `started_at` | A turn opens |
| `{"type":"event_msg","payload":{"type":"task_complete" or "turn_aborted",...}}` | `turn_id`, `timestamp` or `completed_at` | That turn closes |

A session with an open turn is working until neither its file has grown nor the codex process tree has used CPU for 30 minutes (the busy backstop, the same rule as for a Claude Code session, so a long reasoning step or a quiet network-bound command does not let the Mac sleep mid-turn); after that it is uncertain (it keeps nothing awake and holds the end action off). No open turn means idle. Message text, tool output and every other line kind are passed over. A file that does not parse as this format, or a codex process with no readable file, is not claimed: that process is then watched as below. Each codex process gets the files it holds open, so two in one folder each have their own; only when the open files cannot be listed does the process whose working folder matches the session's win, else the most recently started.

The reader was checked, read-only, against 21 real rollout files on the author's Mac (15 from the 0.169 alpha, 6 from the 0.173 alpha): every one was recognized and every turn in them had ended. No Codex process was running at the time, so a live turn has not yet been seen on a real Mac; see check 16 in [TESTING.md](TESTING.md).

### Other agent tools, by their process

A process is matched by its name (the kernel keeps 16 characters of it), or, when it is a script host (`node`, `bun`, `deno`, `python`, `python3`, `python3.N`), by the script it runs, in the forms the tools install: an entry point named after the tool in a `bin` folder, the npm package it lies in, a script named after the tool inside `node_modules` or `site-packages`, or `python -m` with the tool's own module. An ordinary script that happens to be called `claude.py` or `gemini.js` elsewhere is not matched. For script hosts the command line is read once per process and only the matched name is kept. The built-in table, plus the names in the `customAgentNames` setting:

| Tool | Process name | npm package (script form) |
|---|---|---|
| Aider | `aider` | none; also `python -m aider` or `python -m aider.main` |
| Amp | `amp` | `@sourcegraph/amp` |
| Crush | `crush` | `@charmland/crush` |
| Cursor Agent | `cursor-agent` | none |
| Gemini CLI | `gemini` | `@google/gemini-cli` |
| GitHub Copilot CLI | `copilot` | `@github/copilot` |
| Goose | `goose` | none |
| opencode | `opencode` | `opencode-ai` |
| Qwen Code | `qwen` | `@qwen-code/qwen-code` |
| Codex (when its files cannot be read) | `codex` | `@openai/codex` |
| Claude Code (a process with no session file) | `claude` | `@anthropic-ai/claude-code` |

A row shows the tool's name, the time since its process started and its working folder. One row per tool and process tree: a helper or native child under a process of the same tool folds into it, and anything under a Claude Code or Codex session already listed is skipped. A row works while its process tree uses CPU by the background-command rule above, is idle after 10 quiet minutes (a process seen for the first time counts as working), and is uncertain when its CPU cannot be read. It is never "waiting". An empty process table is a blind scan and holds the end action off.

### What is not seen

Last Track reads the process table and the folders of the Mac it runs on, as your user. It does not see:

- an agent that runs in a container or a virtual machine (Docker, Lima, Parallels, a development container), because its process and its files are not on this Mac's process table or in these folders. The Mac does not count it as work and may sleep or shut down under it;
- an agent that runs on another machine over SSH (the local `ssh` process is not an agent, and the remote files are not read);
- an agent tool that is not in the table of "Other agent tools" and not named in the `customAgentNames` setting;
- a session in a folder macOS guards, or outside the home folder, that was found only through an environment variable (see above); such a process is watched by CPU only. A folder you add in `extraClaudeRoots` is read wherever it is.

If you start long work in one of these, keep the Mac awake by hand (`lasttrack hold for 2h`) and do not rely on an armed end action.

### Not read

`*.key` files, `.credentials.json`, settings, history, the contents of conversations beyond the title lines and timestamps described above, and everything else under `~/.claude`. Under `~/.codex`: everything but the rollout lines above (no `auth.json`, no history, no configuration).

## Setup limits that depend on the Mac

### One account per Mac for the lid-closed mode

The sudoers rule `/etc/sudoers.d/lasttrack` and the boot-reset daemon name one user and that user's support folder. If a second account on the same Mac installs the permission, it replaces the first account's, and the first account's lid-closed switch asks for the administrator prompt again.

### Account names the permission accepts

The first character is an ASCII letter or an underscore; the rest are ASCII letters, digits, underscores, hyphens or full stops; at most 255 characters. Names such as `john.smith` or `Robin` work. Refused: a name that sudoers would read as an alias (a capital letter followed only by capitals, digits and underscores, such as `ALL`), the sudoers words `Defaults`, `User_Alias`, `Runas_Alias`, `Host_Alias`, `Cmnd_Alias` and `Cmd_Alias`, and any name with a space, an accent or another symbol. The home folder must be an absolute path with no single quote and no `.`, `..` or empty component; a home outside `/Users` works. When the install fails for another reason than cancelling the dialog, the panel shows a line that starts "The permission could not be installed:" and gives the reason.

### A rule from an earlier build

A rule written by an earlier build also allowed `/sbin/shutdown -h now`. It still works for the lid-closed mode, but it is detected (two list-only `sudo -n -l` probes), `lasttrack doctor` says so, and the panel offers "Reinstall permission", which writes the current two-command rule. See [SECURITY.md](../SECURITY.md).

### Open at Login

- The login item points at the copy that is running (its bundle executable), so a copy in `/Applications` works as well as one in `~/Applications`. `scripts/install.sh` writes the `~/Applications` path with the same keys.
- It is refused, with the panel line "Open at Login needs Last Track to stay in one place: move it to the Applications folder first.", for a copy that cannot stay in place: one translocated by Gatekeeper (a path with `/AppTranslocation/`), one inside a folder named `build` or `.build`, or one under `/Volumes/` on a volume that is read-only, removable or ejectable (a disk image, a USB stick, a read-only share). A copy on a second internal volume is accepted. The switch stays off and nothing is written. A dry run is never refused. The line goes away at the next attempt or the next launch.
- The switch reads on only when the login item file exists, points at an executable that exists, and that executable is the copy that is running. A file that points at a deleted path or at another copy reads as off, and `lasttrack doctor` says which path it points at; turning the switch on again rewrites it for the running copy.
- The file takes effect at the next login. The app never runs `launchctl` for it.

## What the maker documents, and what it does not

This is from Claude Code's public documentation as read on 2026-12-06. Check the current pages before relying on it.

| Signal | Status |
|---|---|
| `claude agents --json` | **Documented**, and described as the supported way to read session state from outside Claude Code (for example from a status bar). It is part of the agent view, which is labelled a research preview whose interface may change. Last Track does not call it today. |
| `~/.claude/sessions/*.json` | The folder's existence and purpose are documented ("one small file per running session, used to detect concurrent sessions and crashes"). The fields are not: they were observed, not promised. |
| `~/.claude/projects/<project>/<session>.jsonl` and `<session>/subagents/` | Their existence is documented as application data (the conversation transcript and subagent transcripts in the same format). No stability promise for the format. |
| Workflow journals, `meta.json` files, background-command shell snapshots | Not found in the documentation. Read from observation. |
| Third-party tools reading `~/.claude` | No statement found either way. Treat this as unknown, not as permission. |

In short: the supported route exists and is `claude agents --json`; the files Last Track reads are the ones it can read without Claude Code running anything for it, and they are not a contract. A cross-check against the supported route is a candidate for future work.

## When a format changes

The app is built to fail toward doing less damage, in a visible way:

- A file that no longer parses is skipped. A `<pid>.json` that does not parse but belongs to a live Claude Code process is counted as an unrecognized session.
- A Claude Code session that has said `busy` for 30 minutes while the processes under it (shells, tools, helpers) used no CPU and its transcript did not grow (the session process's own CPU is not counted: it redraws its terminal even while stuck) is "uncertain" too, so a session stuck on busy cannot keep the Mac awake forever.
- A session whose `status` is a value the app does not know is "uncertain". So is an unrecognized file. An uncertain session is never counted as an agent, never keeps the Mac awake, **and holds the shutdown off**: the grace period does not run and a running countdown is cancelled. `lasttrack status` and `doctor` say how many there are (`uncertainCount`).
- A sessions folder that exists but cannot be read, or an empty process table while a session claims to be idle or unknown, marks the scan as failed (`scanFailed`). That also holds the shutdown off.
- Renamed or moved subagent and workflow files make those children disappear from the list. The parent session still shows, and while it is busy it still counts as work. A parent that is idle and only waits on its children would look finished; see the remaining risk below.
- If a title line changes shape, the session falls back to its `name` or the last component of its working directory.
- Codex: a rollout file in which no line is of a known kind (`session_meta`, `event_msg`, `response_item`, `turn_context`, `compacted`) is an unknown format. If a Codex process has only such files, it is not claimed and is watched by its process instead (it works while it uses CPU, with no knowledge of turns). An unknown file beside readable ones counts as an uncertain session, which holds the end action off. The case to watch: if Codex renames `task_started` or `task_complete` but keeps its other line kinds, the file still looks readable, no turn ever opens, and the session reads as idle. Run `lasttrack doctor` and file an issue with the Codex version and the names of the keys if a working Codex session is missing from the list.

The risk that remains: a change that makes a working session look `idle` with no children would let an armed shutdown start while work goes on. The countdown is visible and cancellable for 60 seconds, which is the last line of defence. If you see a mismatch between the popover and what Claude Code is doing, run `lasttrack doctor`, and please file an issue with its output and your Claude Code version.

## Reporting a format change

Use the bug form and include `lasttrack doctor` output (it contains versions and permission states, no session names) and the Claude Code version. If you are comfortable sharing it, the **names of the keys** that changed in a session file (not their values) help most.
