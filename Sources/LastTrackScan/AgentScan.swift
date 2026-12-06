import LastTrackCore
import Foundation

/// The providers beside the Claude Code scan, in the order they run: the extra Claude folders
/// first (their sessions are Claude Code's own), then Codex's rollout files, then the process-only
/// watcher, which takes whatever agent process is left. They share one process table per pass,
/// and reuse `scanner`'s when the composer is given that scan's `takenAt` as its `now`.
public enum StandardAgentProviders {
    public static func make(
        paths: LastTrackPaths, processes: any ProcessInspecting, clock: any WallClock = SystemWallClock(),
        sharingTableWith scanner: SessionScanner? = nil
    ) -> [any AgentProviding] {
        let table = ProcessTableSource(processes: processes, primary: scanner)
        return [
            ClaudeRootsProvider(paths: paths, table: table, clock: clock),
            CodexRolloutProvider(paths: paths, table: table),
            ProcessAgentWatcher(table: table),
        ]
    }
}

/// The whole scan of one pass: Claude Code's default folder, then the standard providers merged
/// by `AgentScanComposer`. Used by the CLI's local scan; reuse one instance, its caches make the
/// next pass cheap.
public final class AgentScan: Sendable {
    public let scanner: SessionScanner
    public let providers: [any AgentProviding]

    public init(paths: LastTrackPaths, processes: any ProcessInspecting, clock: any WallClock = SystemWallClock()) {
        scanner = SessionScanner(paths: paths, processes: processes, clock: clock)
        providers = StandardAgentProviders.make(paths: paths, processes: processes, clock: clock, sharingTableWith: scanner)
    }

    public func scan(_ settings: ScanSettings) -> Snapshot {
        let primary = scanner.scan()
        return AgentScanComposer.compose(primary, providers: providers, settings: settings, now: primary.takenAt)
    }
}
