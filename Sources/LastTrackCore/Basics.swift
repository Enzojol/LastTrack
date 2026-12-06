import Foundation

public enum LastTrackVersion {
    public static let current = "0.1.0"
    public static let bundleIdentifier = "dev.lasttrack.app"
    /// The name the owner reads in the popover, the CLI and the administrator prompt.
    public static let appName = "Last Track"
    /// The command-line tool, as typed.
    public static let cliName = "lasttrack"
    /// The menu-bar app's executable inside the bundle.
    public static let appExecutableName = "LastTrackApp"
}

public enum LastTrackError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A stub entry point that its module owner has not written yet.
    case notImplemented(String)

    public var description: String {
        switch self {
        case .notImplemented(let what): "not implemented: \(what)"
        }
    }
}

/// Exit codes of the `lasttrack` CLI, part of its documented contract.
public enum CLIExitCode: Int32, Sendable {
    case ok = 0
    case appUnreachable = 1
    case usage = 2
    case refused = 3
    /// A switching request timed out after it was sent: it may have been applied. The CLI prints
    /// the switch state read afterwards, or says it is unknown.
    case maybeApplied = 4
}

/// Values the policy, scanner and UI agree on. Not user settings.
public enum Tunables {
    /// Seconds between two app ticks (scan, policy step, effects).
    public static let tickInterval: TimeInterval = 2
    /// Lid-awake keeps holding this long after the last work ended.
    public static let lidAwakeTail: TimeInterval = 60
    /// Length of the shutdown countdown.
    public static let countdownDuration: TimeInterval = 60
    /// The Mac sleeping longer than this between two ticks restarts a running grace period or
    /// countdown in full. A tick that was only slow never does.
    public static let clockGapThreshold: TimeInterval = 10
    /// Battery guard re-acquires only above `batteryFloor + batteryHysteresis` (or on AC).
    public static let batteryHysteresis = 5
    /// Consecutive ticks with an existing battery that cannot be read before a hold is released.
    public static let batteryUnreadableTicks = 3
    /// A subagent silent this long is dropped unless its parent session is busy.
    public static let staleSubagentAge: TimeInterval = 30 * 60
    /// A background shell is active while its subtree grows by more than this many CPU seconds
    /// within `shellActivityWindow`; idle for `staleSubagentAge`, it no longer keeps the Mac awake.
    public static let shellActivityCPU: TimeInterval = 2
    public static let shellActivityWindow: TimeInterval = 5 * 60
    /// Wait after the graceful shutdown request before the forced tier.
    public static let shutdownFallbackDelay: TimeInterval = 90
    /// A session with more children than this shows `childrenShownWhenTruncated` and a "+ N more" row.
    public static let maxChildrenBeforeTruncation = 6
    public static let childrenShownWhenTruncated = 5

    /// Busy backstop: a session that reports busy while its process tree used no CPU (less than
    /// `shellActivityCPU` within `shellActivityWindow`) and its transcript did not grow for this
    /// long is `AgentSession.stalled`: uncertain, it keeps nothing awake and holds the end action off.
    public static let busyBackstopAge: TimeInterval = 30 * 60
    /// A Codex rollout file that grew within this window is a sign of life for an open turn.
    public static let codexRecentWriteAge: TimeInterval = 5 * 60
    /// An agent watched only by its process (no file to read) is working while its process tree
    /// uses CPU, and idle after this long without (it then holds nothing).
    public static let processAgentQuietAge: TimeInterval = 10 * 60
    /// A session waiting for the owner this long posts the "waiting for you" notification, once
    /// per waiting stretch.
    public static let waitingNotificationDelay: TimeInterval = 30
    /// Claude Code folders scanned at most: the default one, the extra ones from the settings and
    /// the ones found in a Claude process's `CLAUDE_CONFIG_DIR`, in that order.
    public static let maxClaudeRoots = 8
}

/// The `--dry-run` launch flag or `LASTTRACK_DRY_RUN=1` turns every system action into a log line.
public enum DryRun {
    public static let flag = "--dry-run"
    public static let environmentKey = "LASTTRACK_DRY_RUN"

    public static func isRequested(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        arguments.dropFirst().contains(flag) || environment[environmentKey] == "1"
    }
}
