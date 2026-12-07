import Foundation

/// The settings a scan pass needs, read from `Settings` on every tick so a change takes effect
/// without a relaunch.
public struct ScanSettings: Equatable, Sendable {
    /// Extra Claude Code folders (`Settings.extraClaudeRoots`), as the owner wrote them (`~` allowed).
    public var extraClaudeRoots: [String]
    /// Extra command names to watch by their process (`Settings.customAgentNames`).
    public var customAgentNames: [String]

    public init(extraClaudeRoots: [String] = [], customAgentNames: [String] = []) {
        self.extraClaudeRoots = extraClaudeRoots
        self.customAgentNames = customAgentNames
    }
}

extension Settings {
    public var scanSettings: ScanSettings {
        ScanSettings(extraClaudeRoots: extraClaudeRoots, customAgentNames: customAgentNames)
    }
}

/// What a provider is told on each pass.
public struct AgentScanContext: Sendable {
    public var now: Date
    public var settings: ScanSettings
    /// Processes already accounted for by the scan and the providers before this one: a provider
    /// skips them and everything below them (a codex started by a Claude session's Bash tool is that
    /// session's background command, not a second agent).
    public var claimedPIDs: Set<Int32>

    public init(now: Date, settings: ScanSettings, claimedPIDs: Set<Int32> = []) {
        self.now = now
        self.settings = settings
        self.claimedPIDs = claimedPIDs
    }
}

/// One provider's findings for one pass.
public struct AgentProviderResult: Equatable, Sendable {
    /// Live sessions, in the same shape and under the same rules as Claude Code's
    /// (`AgentSession.kind` and `source` say where they come from). Ids must not collide with
    /// another provider's: Codex uses its session id, process-only agents `process-<pid>`.
    public var sessions: [AgentSession]
    /// The processes these sessions stand for, supervisors and helpers included, so that later
    /// providers do not list them again.
    public var claimedPIDs: Set<Int32>
    /// Live agents this provider found but cannot judge (an unreadable file of a live process
    /// that no fallback took): they hold the end action off, like an unrecognized session file.
    public var uncertainCount: Int
    /// The provider could not look at all while it had reason to (its folder exists and cannot be
    /// read): the scan is blind, the end action waits.
    public var failed: Bool
    /// Claude Code folders this provider scanned (absolute paths), for doctor.
    public var claudeRoots: [String]
    /// Claude Code folders found in a process's environment and left unread because macOS guards
    /// them or they are outside the home folder (absolute paths), for doctor.
    public var skippedClaudeRoots: [String] = []
    /// Codex folders named by a Codex process's `CODEX_HOME` and left unread for the same reasons
    /// (absolute paths), for doctor.
    public var skippedCodexRoots: [String] = []

    public init(
        sessions: [AgentSession] = [], claimedPIDs: Set<Int32> = [], uncertainCount: Int = 0, failed: Bool = false,
        claudeRoots: [String] = []
    ) {
        self.sessions = sessions
        self.claimedPIDs = claimedPIDs
        self.uncertainCount = uncertainCount
        self.failed = failed
        self.claudeRoots = claudeRoots
    }

    public static let empty = AgentProviderResult()
}

/// A source of agents beside the Claude Code scanner: the Codex reader, the process-only watcher,
/// the extra Claude Code folders. Called off the main actor once per tick, in order, after the
/// Claude Code scan. Must not block for long and must never write anything.
public protocol AgentProviding: Sendable {
    func scan(_ context: AgentScanContext) -> AgentProviderResult
}

/// Merges the providers' findings into the Claude Code snapshot. Shared by the app's tick and the
/// CLI's local scan, so both count the same agents.
public enum AgentScanComposer {
    /// Runs `providers` in order, each told the pids claimed so far (the snapshot's session pids
    /// first), and merges their results. A session whose id is already present is dropped.
    public static func compose(
        _ primary: Snapshot, providers: [any AgentProviding], settings: ScanSettings, now: Date
    ) -> Snapshot {
        var snapshot = primary
        var claimed = Set(primary.sessions.map(\.pid))
        for provider in providers {
            let result = provider.scan(AgentScanContext(now: now, settings: settings, claimedPIDs: claimed))
            snapshot.merge(result)
            claimed.formUnion(result.claimedPIDs)
            claimed.formUnion(result.sessions.map(\.pid))
        }
        return snapshot
    }
}

extension Snapshot {
    /// Adds a provider's findings: new sessions (by id), its uncertain count, its blindness, its
    /// scanned folders and the folders it left unread.
    public mutating func merge(_ result: AgentProviderResult) {
        let known = Set(sessions.map(\.id))
        sessions += result.sessions.filter { !known.contains($0.id) }
        unrecognizedSessionCount += max(0, result.uncertainCount)
        scanFailed = scanFailed || result.failed
        for root in result.claudeRoots where !claudeRoots.contains(root) {
            claudeRoots.append(root)
        }
        for root in result.skippedClaudeRoots where !skippedClaudeRoots.contains(root) {
            skippedClaudeRoots.append(root)
        }
        for root in result.skippedCodexRoots where !skippedCodexRoots.contains(root) {
            skippedCodexRoots.append(root)
        }
    }
}

/// Agents watched by their process only (F6): no file is read, the process tree's CPU says
/// whether one works (`Tunables.processAgentQuietAge`).
public enum ProcessOnlyAgents {
    /// Executable names watched without any setting. The scan lane may extend this table; the
    /// owner adds more with `Settings.customAgentNames`. Claude Code and Codex are not here: they
    /// have their own readers.
    public static let builtInNames: [String] = ["aider", "amp", "copilot", "crush", "cursor-agent", "gemini", "goose", "opencode", "qwen"]

    /// The names watched for these settings: the table, then the owner's, without duplicates.
    public static func names(_ settings: ScanSettings) -> [String] {
        builtInNames + settings.customAgentNames.filter { !builtInNames.contains($0) }
    }

    /// A process-only session's id: unique per process, never a file name.
    public static func sessionID(pid: Int32) -> String { "process-\(pid)" }
}
