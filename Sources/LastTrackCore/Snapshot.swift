import Foundation

/// `status` field of `~/.claude/sessions/<pid>.json`. Unknown values decode as `.unknown`.
public enum SessionStatus: String, Codable, Equatable, Sendable, CaseIterable {
    case busy
    case idle
    case waiting
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SessionStatus(rawValue: raw) ?? .unknown
    }

    public init(parsing raw: String?) {
        self = raw.flatMap(SessionStatus.init(rawValue:)) ?? .unknown
    }
}

/// Which tool a session belongs to. The display shows it on each row when more than one tool is
/// present (`PopoverState.showsToolBadges`).
public enum AgentKind: String, Codable, Equatable, Sendable, CaseIterable {
    case claudeCode
    case codex
    /// Any other agent tool, watched by its process (`SessionSource.process`).
    case other
}

/// Where a session was read from, which says how much is known about it.
public enum SessionSource: String, Codable, Equatable, Sendable, CaseIterable {
    /// Claude Code's `sessions/<pid>.json` under one of the scanned Claude folders.
    case sessionFile
    /// A Codex rollout file (`rollout-*.jsonl` under the Codex sessions folder).
    case rollout
    /// Only a live process: a known agent tool, a name from `Settings.customAgentNames`, a Codex
    /// whose files cannot be read, or a Claude process with no session file. Busy while its process
    /// tree uses CPU, idle after `Tunables.processAgentQuietAge` without; never waiting.
    case process
}

public enum ChildKind: String, Codable, Equatable, Sendable {
    /// Agent-tool subagent (`subagents/agent-<id>.meta.json`).
    case agent
    /// Workflow agent (`subagents/workflows/wf_<run>/agent-<id>.meta.json`).
    case workflow
}

/// A running subagent under a live session. The scanner only emits running children.
public struct AgentChild: Codable, Equatable, Sendable, Identifiable {
    /// The 17-hex agent id.
    public var id: String
    /// Meta `description` (Agent tool) or journal/meta label (workflow).
    public var name: String
    public var kind: ChildKind
    /// `workflowPhase` for workflow agents, nil otherwise.
    public var phase: String?
    /// First timestamp of the agent `.jsonl`, else the file's creation time.
    public var since: Date

    public init(id: String, name: String, kind: ChildKind, phase: String? = nil, since: Date) {
        self.id = id
        self.name = name
        self.kind = kind
        self.phase = phase
        self.since = since
    }
}

/// One live agent session: a Claude Code CLI process with its session file, a Codex session read
/// from its rollout file, or an agent watched only by its process (`source`).
public struct AgentSession: Codable, Equatable, Sendable, Identifiable {
    /// `sessionId` for Claude Code, the rollout's session id for Codex, `process-<pid>` for a
    /// process-only agent. Unique within a snapshot.
    public var id: String
    public var pid: Int32
    /// First found: the latest transcript `customTitle` (a user rename), a user-given `name`, the
    /// latest transcript `aiTitle`, a derived `name`, the last path component of `cwd`.
    public var name: String
    public var status: SessionStatus
    /// Start of the current stretch: `statusUpdatedAt` for busy/idle/waiting. When the session is
    /// idle but works through children or shells, the scanner may use the earliest child start.
    public var since: Date
    public var cwd: String
    /// `waitingFor` when status is waiting.
    public var waitingFor: String?
    /// `entrypoint` (`cli`, `sdk-cli`, ...), informative only.
    public var entrypoint: String?
    /// Running Bash tool processes (`/.claude/shell-snapshots/` in argv) descending from `pid`.
    public var backgroundShellCount: Int
    /// Running subagents, any order; views sort them.
    public var children: [AgentChild]
    /// The Claude process is stopped (SIGSTOP, ^Z): still listed and still holding off the
    /// shutdown (the owner may resume it), but its work cannot progress, so it keeps nothing awake.
    public var suspended: Bool
    /// Background shells that used no CPU for a long while, in a session that is not busy (always
    /// 0 when busy). They hold off the shutdown but keep nothing awake. At most `backgroundShellCount`.
    public var idleShellCount: Int
    /// The tool the session belongs to.
    public var kind: AgentKind
    /// Where it was read from.
    public var source: SessionSource
    /// The Claude Code folder it was found under, by its last path component (".claude",
    /// ".claude-work"); nil for other tools. Shown only when sessions from more than one folder
    /// are present (`PopoverState.showsProfiles`).
    public var profile: String?
    /// Busy backstop (`Tunables.busyBackstopAge`): the status says busy, but the process tree used
    /// no CPU and the transcript did not grow for that long. A stalled session is uncertain: not
    /// working (unless children or shells work), never hold-work, and it holds the end action off.
    public var stalled: Bool

    public init(
        id: String, pid: Int32, name: String, status: SessionStatus, since: Date, cwd: String,
        waitingFor: String? = nil, entrypoint: String? = nil, backgroundShellCount: Int = 0,
        children: [AgentChild] = [], suspended: Bool = false, idleShellCount: Int = 0,
        kind: AgentKind = .claudeCode, source: SessionSource = .sessionFile, profile: String? = nil,
        stalled: Bool = false
    ) {
        self.kind = kind
        self.source = source
        self.profile = profile
        self.stalled = stalled
        self.suspended = suspended
        self.idleShellCount = min(max(idleShellCount, 0), backgroundShellCount)
        self.id = id
        self.pid = pid
        self.name = name
        self.status = status
        self.since = since
        self.cwd = cwd
        self.waitingFor = waitingFor
        self.entrypoint = entrypoint
        self.backgroundShellCount = backgroundShellCount
        self.children = children
    }

    /// Busy, and not caught by the busy backstop.
    public var isBusy: Bool { status == .busy && !stalled }

    /// The spec's "working" rule: busy (not stalled), or at least one running child or background shell.
    public var isWorking: Bool {
        isBusy || !children.isEmpty || backgroundShellCount > 0
    }

    /// Live, but its state cannot be told: an unknown status (an unrecognized value, a Codex turn
    /// open with no sign of life) or a stalled busy one, and not working through children or
    /// shells. It holds the end action off without counting as work or keeping anything awake.
    public var isUncertain: Bool {
        !isWorking && (status == .unknown || (status == .busy && stalled))
    }

    /// Waiting for the user, and not working through children or shells.
    public var isWaiting: Bool {
        status == .waiting && !isWorking
    }

    /// Background shells that count as activity (`backgroundShellCount - idleShellCount`).
    public var activeShellCount: Int { backgroundShellCount - idleShellCount }

    /// Working in a way that may keep the Mac awake (both holds): busy, or running children, or an
    /// active background shell; and not suspended.
    public var countsForHolds: Bool {
        !suspended && (isBusy || !children.isEmpty || activeShellCount > 0)
    }
}

/// What the scanner saw at one instant. Only live sessions are included.
public struct Snapshot: Codable, Equatable, Sendable {
    public var takenAt: Date
    public var sessions: [AgentSession]
    /// Live Claude processes whose session file could not be understood (a new format): they
    /// may be working, so they hold off a shutdown without counting as agents.
    public var unrecognizedSessionCount: Int
    /// The sessions folder could not be read (other than missing), or the process table came
    /// back empty while a session's activity depended on it: the scan is blind.
    public var scanFailed: Bool
    /// The Claude Code folders scanned in this pass, default first (absolute paths), for doctor.
    public var claudeRoots: [String]
    /// Folders named by a process's `CLAUDE_CONFIG_DIR` and left unread (`AgentProviderResult`).
    public var skippedClaudeRoots: [String] = []
    /// Folders named by a Codex process's `CODEX_HOME` and left unread (`AgentProviderResult`).
    public var skippedCodexRoots: [String] = []

    public init(
        takenAt: Date, sessions: [AgentSession], unrecognizedSessionCount: Int = 0, scanFailed: Bool = false,
        claudeRoots: [String] = []
    ) {
        self.takenAt = takenAt
        self.sessions = sessions
        self.unrecognizedSessionCount = unrecognizedSessionCount
        self.scanFailed = scanFailed
        self.claudeRoots = claudeRoots
    }

    public static func empty(at date: Date) -> Snapshot {
        Snapshot(takenAt: date, sessions: [])
    }

    public var workingSessions: [AgentSession] { sessions.filter(\.isWorking) }
    public var waitingSessions: [AgentSession] { sessions.filter(\.isWaiting) }

    /// Number shown as "N agents au travail" and next to the bar icon:
    /// each working session counts one, plus one per running child.
    public var agentCount: Int {
        workingSessions.reduce(0) { $0 + 1 + $1.children.count }
    }

    /// Live sessions whose state cannot be told (`AgentSession.isUncertain`), plus unrecognized
    /// session files.
    public var uncertainCount: Int {
        sessions.filter(\.isUncertain).count + unrecognizedSessionCount
    }

    /// More than one tool among the sessions shown (working or waiting): rows carry their tool.
    public var showsToolBadges: Bool {
        Set((workingSessions + waitingSessions).map(\.kind)).count > 1
    }

    /// Sessions shown from more than one Claude Code folder: rows carry their profile.
    public var showsProfiles: Bool {
        Set((workingSessions + waitingSessions).compactMap(\.profile)).count > 1
    }

    public var summary: SnapshotSummary {
        SnapshotSummary(
            workingCount: workingSessions.count,
            waiting: waitingSessions.map {
                WaitingSession(sessionID: $0.id, since: $0.since, countsForHolds: !$0.suspended)
            },
            uncertainCount: uncertainCount,
            scanFailed: scanFailed,
            holdWorkingCount: sessions.filter(\.countsForHolds).count
        )
    }
}

public struct WaitingSession: Codable, Equatable, Sendable {
    public var sessionID: String
    /// When it started waiting (`statusUpdatedAt`).
    public var since: Date
    /// False when the session is suspended: it still holds off the shutdown, but keeps nothing awake.
    public var countsForHolds: Bool

    public init(sessionID: String, since: Date, countsForHolds: Bool = true) {
        self.sessionID = sessionID
        self.since = since
        self.countsForHolds = countsForHolds
    }
}

/// The part of a snapshot the policy needs.
public struct SnapshotSummary: Codable, Equatable, Sendable {
    /// Working sessions (see `AgentSession.isWorking`).
    public var workingCount: Int
    public var waiting: [WaitingSession]
    /// See `Snapshot.uncertainCount`.
    public var uncertainCount: Int
    /// See `Snapshot.scanFailed`.
    public var scanFailed: Bool
    /// Working sessions whose work may keep the Mac awake (see `AgentSession.countsForHolds`);
    /// at most `workingCount`.
    public var holdWorkingCount: Int

    /// `holdWorkingCount` nil means every working session counts for the holds.
    public init(
        workingCount: Int, waiting: [WaitingSession] = [], uncertainCount: Int = 0, scanFailed: Bool = false,
        holdWorkingCount: Int? = nil
    ) {
        self.workingCount = workingCount
        self.holdWorkingCount = min(holdWorkingCount ?? workingCount, workingCount)
        self.waiting = waiting
        self.uncertainCount = uncertainCount
        self.scanFailed = scanFailed
    }

    public static let none = SnapshotSummary(workingCount: 0)
}

public enum WorkRule {
    /// Work present = any working session, or a session that started waiting less than
    /// `waitingPatience` ago, suspended ones included: what the shutdown waits for. Shared by the
    /// policy and `lasttrack wait`.
    public static func isWorkPresent(
        _ summary: SnapshotSummary, now: Date, waitingPatience: TimeInterval
    ) -> Bool {
        if summary.workingCount > 0 { return true }
        return summary.waiting.contains { now.timeIntervalSince($0.since) < waitingPatience }
    }

    /// What may keep the Mac awake (both holds): a working session that counts for the holds, or
    /// a session that started waiting less than `waitingPatience` ago, neither suspended.
    /// Uncertain sessions and a blind scan never count.
    public static func isHoldWorkPresent(
        _ summary: SnapshotSummary, now: Date, waitingPatience: TimeInterval
    ) -> Bool {
        if summary.holdWorkingCount > 0 { return true }
        return summary.waiting.contains { $0.countsForHolds && now.timeIntervalSince($0.since) < waitingPatience }
    }

    /// What holds off the shutdown: work present, or a session whose state cannot be told, or a
    /// blind scan. Never counted as work seen, never a reason to hold the Mac awake.
    public static func blocksShutdown(
        _ summary: SnapshotSummary, now: Date, waitingPatience: TimeInterval
    ) -> Bool {
        isWorkPresent(summary, now: now, waitingPatience: waitingPatience)
            || summary.uncertainCount > 0 || summary.scanFailed
    }
}
