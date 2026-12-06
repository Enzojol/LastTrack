import AgentWakeCore
import Foundation

/// Reads Claude Code's own files under `paths.claudeDirectory` into a `Snapshot`.
///
/// Owner of AgentWakeScan must make `scan()`:
/// - list `paths.claudeSessions/*.json` (never `*.key`), parse defensively (unknown fields
///   ignored, a malformed file skips that entry), and keep a session only when
///   `processes.isClaude(pid:procStart:)` is true;
/// - name it from the latest `ai-title` line (`aiTitle`) of `claudeProjects/*/<sessionId>.jsonl`,
///   else `name`, else the last path component of `cwd`. Read transcripts incrementally, cache by
///   (path, size), never keep or log message contents;
/// - set `since` from `statusUpdatedAt` (epoch ms), `status` with `SessionStatus(parsing:)`,
///   `waitingFor`, `entrypoint`;
/// - add running Agent-tool subagents (`<sessionId>/subagents/agent-<id>.meta.json` without
///   `finished: true`) and running workflow agents (`subagents/workflows/wf_<run>/` with
///   `journal.jsonl` `started` and no `result`, and no `<sessionId>/workflows/wf_<run>.json`);
///   a child's `since` is the first timestamp of its `.jsonl`, else the file creation time;
///   drop a child whose `.jsonl` is older than `staleAfter` unless the parent is `busy`;
///   see research/local-state.md, including its skeptic pass on started-without-result;
/// - count `backgroundShellCount` from `processes.listProcesses()`: command lines containing
///   `/.claude/shell-snapshots/` whose ancestor chain reaches the session pid;
/// - return `Snapshot(takenAt: clock.now(), sessions:)`. Never throw, never crash on bad input.
///
/// Called every 2 s off the main actor; must stay cheap and thread safe.
public final class SessionScanner: Sendable {
    public let paths: AgentWakePaths
    public let processes: any ProcessInspecting
    public let clock: any WallClock
    public let staleAfter: TimeInterval

    public init(
        paths: AgentWakePaths,
        processes: any ProcessInspecting,
        clock: any WallClock = SystemWallClock(),
        staleAfter: TimeInterval = Tunables.staleSubagentAge
    ) {
        self.paths = paths
        self.processes = processes
        self.clock = clock
        self.staleAfter = staleAfter
    }

    public func scan() -> Snapshot {
        // Stub: no session parsing yet.
        .empty(at: clock.now())
    }
}
