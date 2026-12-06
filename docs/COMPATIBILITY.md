# Compatibility with Claude Code

Last Track finds working agents by reading files that Claude Code already writes. It installs no hook. The price of that choice is that it depends on file formats which Claude Code's maker does not promise to keep. This page lists exactly what is read, what is known about its stability, and how the app behaves when a format changes.

## Version tested

| Component | Version |
|---|---|
| Claude Code | 2.1.337 |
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

### Not read

`*.key` files, `.credentials.json`, settings, history, the contents of conversations beyond the title lines and timestamps described above, and everything else under `~/.claude`.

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
- A session whose `status` is a value the app does not know is "uncertain". So is an unrecognized file. An uncertain session is never counted as an agent, never keeps the Mac awake, **and holds the shutdown off**: the grace period does not run and a running countdown is cancelled. `lasttrack status` and `doctor` say how many there are (`uncertainCount`).
- A sessions folder that exists but cannot be read, or an empty process table while a session claims to be idle or unknown, marks the scan as failed (`scanFailed`). That also holds the shutdown off.
- Renamed or moved subagent and workflow files make those children disappear from the list. The parent session still shows, and while it is busy it still counts as work. A parent that is idle and only waits on its children would look finished; see the remaining risk below.
- If a title line changes shape, the session falls back to its `name` or the last component of its working directory.

The risk that remains: a change that makes a working session look `idle` with no children would let an armed shutdown start while work goes on. The countdown is visible and cancellable for 60 seconds, which is the last line of defence. If you see a mismatch between the popover and what Claude Code is doing, run `lasttrack doctor`, and please file an issue with its output and your Claude Code version.

## Reporting a format change

Use the bug form and include `lasttrack doctor` output (it contains versions and permission states, no session names) and the Claude Code version. If you are comfortable sharing it, the **names of the keys** that changed in a session file (not their values) help most.
