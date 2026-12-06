import LastTrackCore
import Foundation

/// Claude Code folders beside the default one (F7): the owner's `extraClaudeRoots`, then the
/// folders named by `CLAUDE_CONFIG_DIR` in the environment of live Claude processes that the
/// default folder did not account for. Each is scanned by its own `SessionScanner`, under exactly
/// the default folder's rules, and its sessions carry the folder's last path component as their
/// profile.
///
/// Rules:
/// - At most `Tunables.maxClaudeRoots` folders in all, the default one included; the extra ones
///   in the order above, without duplicates (`~` expanded, paths standardized) or the default.
/// - A Claude process is a process named `claude` that no earlier scan claimed. Its
///   `CLAUDE_CONFIG_DIR` is read once per process (one same-user sysctl), and only that variable.
/// - A Claude process whose folder is beyond the cap, or that has no session file in any folder,
///   is left to the process-only watcher.
/// - Each folder's unreadable session files and blind scans count as they do for the default one.
/// - A dry run pointed at another folder (`LASTTRACK_CLAUDE_ROOT`) leaves alone the Claude
///   processes that use the real `~/.claude`: that folder is the one the dry run replaces, so those
///   processes and everything below them are claimed without a row, never shown as process-only
///   agents of the dry run's world.
public final class ClaudeRootsProvider: AgentProviding {
    let defaultRoot: String
    /// The real `~/.claude` in a dry run whose folder is overridden; nil otherwise.
    let replacedRoot: String?
    let home: String
    let table: ProcessTableSource
    let clock: any WallClock
    private let state = Locked(RootsState())

    public static let configDirectoryKey = "CLAUDE_CONFIG_DIR"

    public convenience init(paths: LastTrackPaths, processes: any ProcessInspecting, clock: any WallClock = SystemWallClock()) {
        self.init(paths: paths, table: ProcessTableSource(processes: processes), clock: clock)
    }

    init(paths: LastTrackPaths, table: ProcessTableSource, clock: any WallClock) {
        defaultRoot = SessionScanner.directoryPath(paths.claudeDirectory)
        home = SessionScanner.directoryPath(paths.home)
        let realDefault = SessionScanner.directoryPath(paths.home.appending(path: ".claude", directoryHint: .isDirectory))
        replacedRoot = paths.dryRun && realDefault != defaultRoot ? realDefault : nil
        self.table = table
        self.clock = clock
    }

    var processes: any ProcessInspecting { table.processes }

    public func scan(_ context: AgentScanContext) -> AgentProviderResult {
        let (entries, tree) = table.pass(at: context.now)
        var replaced: Set<Int32> = []
        let roots: [(path: String, scanner: SessionScanner)] = state.withLock { state in
            self.roots(context: context, entries: entries, tree: tree, replaced: &replaced, state: &state)
        }
        var result = AgentProviderResult(claimedPIDs: replaced, claudeRoots: roots.map { $0.path })
        for root in roots {
            let snapshot = root.scanner.scan()
            result.sessions += snapshot.sessions
            result.claimedPIDs.formUnion(snapshot.sessions.map { $0.pid })
            // Counted as uncertain already: not a process-only row as well.
            result.claimedPIDs.formUnion(root.scanner.lastUnrecognizedPIDs.pids)
            result.uncertainCount += snapshot.unrecognizedSessionCount
            result.failed = result.failed || snapshot.scanFailed
        }
        return result
    }

    /// The folders to scan this pass, each with its scanner (kept across passes for its caches).
    private func roots(
        context: AgentScanContext, entries: [ProcessEntry], tree: ProcessTree, replaced: inout Set<Int32>,
        state: inout RootsState
    ) -> [(path: String, scanner: SessionScanner)] {
        var seenPIDs: Set<Int32> = []
        var discovered: [String] = []
        let excluded = tree.subtrees(of: context.claimedPIDs)
        for process in entries where process.commandLine == "claude" && !excluded.contains(process.pid) {
            seenPIDs.insert(process.pid)
            let value: String?
            if let cached = state.environment[process.pid] {
                value = cached.value
            } else {
                value = processes.environmentValue(Self.configDirectoryKey, pid: process.pid)
                state.environment[process.pid] = EnvironmentEntry(value: value)
            }
            if let replacedRoot, (value.flatMap(normalized) ?? replacedRoot) == replacedRoot {
                replaced.insert(process.pid)
            } else if let value {
                discovered.append(value)
            }
        }
        state.environment = state.environment.filter { seenPIDs.contains($0.key) }

        var paths: [String] = []
        for raw in context.settings.extraClaudeRoots + discovered {
            guard let path = normalized(raw), path != defaultRoot, !paths.contains(path) else { continue }
            paths.append(path)
        }
        paths = Array(paths.prefix(max(0, Tunables.maxClaudeRoots - 1)))

        state.scanners = state.scanners.filter { paths.contains($0.key) }
        return paths.map { path in
            let scanner = state.scanners[path] ?? SessionScanner(
                paths: LastTrackPaths(home: URL(filePath: home, directoryHint: .isDirectory),
                                      claudeDirectory: URL(filePath: path, directoryHint: .isDirectory)),
                processes: processes, clock: clock)
            state.scanners[path] = scanner
            return (path, scanner)
        }
    }

    /// `~` expanded against the scanned home, standardized, without a trailing slash; nil for a
    /// relative path or an empty one.
    func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = trimmed == "~" ? home : trimmed.hasPrefix("~/") ? home + trimmed.dropFirst(1) : trimmed
        guard expanded.hasPrefix("/") else { return nil }
        return SessionScanner.directoryPath(URL(filePath: (expanded as NSString).standardizingPath, directoryHint: .isDirectory))
    }
}

struct EnvironmentEntry: Sendable {
    var value: String?
}

struct RootsState: Sendable {
    var scanners: [String: SessionScanner] = [:]
    /// `CLAUDE_CONFIG_DIR` per live Claude pid, forgotten when the process is gone.
    var environment: [Int32: EnvironmentEntry] = [:]
}
