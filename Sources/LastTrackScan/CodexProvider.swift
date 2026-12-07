import LastTrackCore
import Foundation

/// Codex sessions, read from Codex's own rollout files with no hook (F5).
///
/// Rules:
/// - A live Codex is a process named `codex` that no earlier provider claimed (a codex started by a
///   Claude session's Bash tool is that session's background command) and that has no `codex`
///   ancestor (helpers and the native child of a launcher fold into the topmost one). Without a
///   live Codex nothing is read at all.
/// - The Codex folders: the default one (`~/.codex`), the one `CODEX_HOME` names in the app's own
///   environment, and the `CODEX_HOME` of every live Codex process (read once per process, one
///   same-user sysctl, only that variable), one scan of each, without duplicates (compared with
///   their links followed). A Codex process is what the process-only watcher recognizes as `codex`:
///   the native binary, or the package run by a script host (`node .../@openai/codex/...`). The
///   folder of a process is read only when it lies under the home folder and outside the places
///   macOS guards with a privacy prompt (`ProtectedFolders`), as for the extra Claude folders, and
///   a folder refused for that is named in doctor; no more than `Tunables.maxClaudeRoots` folders
///   in all. A process with a folder of its own is matched only to files in that folder; one whose
///   folder is left unread (guarded, outside the home folder, or past the limit) is matched to no
///   file at all, held or not, and is left to the process-only watcher.
/// - Its files: the `rollout-*.jsonl` files under a Codex sessions folder that the process (or a
///   `codex` process below it) holds open: Codex keeps a session's file open while the session
///   lives, so a file nobody holds is an ended session (a finished or killed `codex exec`, a crashed
///   CLI) and is skipped, and two Codex processes in one folder each get their own file. Only for a
///   process whose open files cannot be listed does the older rule apply: files modified at or
///   after it started, the one in the file's working folder winning, else the newest. Compressed
///   archives are never read. Subagent threads are skipped (out of scope; their parent's open turn
///   covers them).
/// - Each file is tailed incrementally (offset and inode cached, a file that shrinks or is
///   replaced is read again from the start, a partial last line waits for the next pass).
/// - Status: an open turn (`task_started` without its `task_complete` or `turn_aborted`) is busy
///   until neither the file's growth nor the Codex process tree's activity (the shared CPU rule)
///   has been seen for `quietAge`, the busy backstop's `Tunables.busyBackstopAge`, the same rule as
///   a Claude session's; then it is unknown (uncertain: holds the end action off, keeps nothing
///   awake). A long reasoning step or a quiet network-bound tool writes nothing and uses little
///   CPU for minutes, and must not let the Mac sleep mid-turn. No open turn is idle.
/// - A Codex whose files are all unreadable or of an unknown format, or that has no file yet, is
///   not claimed: the process-only watcher shows it by its CPU (F6). An unknown file beside known
///   ones counts as uncertain.
/// - The process table came back empty while a Codex folder exists: the scan is blind.
/// - The name is the session's working folder name. Only event kinds, turn ids, times, the
///   session id and its folder are kept.
public final class CodexRolloutProvider: AgentProviding {
    /// The folders every pass scans: the default one, then the app's own `CODEX_HOME`, each with
    /// its links followed (the key used to tell two spellings of one folder apart).
    let baseRoots: [(path: String, key: String)]
    let home: String
    let table: ProcessTableSource
    let quietAge: TimeInterval
    private let state = Locked(CodexScanState())

    public convenience init(paths: LastTrackPaths, processes: any ProcessInspecting) {
        self.init(paths: paths, table: ProcessTableSource(processes: processes))
    }

    init(paths: LastTrackPaths, table: ProcessTableSource, quietAge: TimeInterval = Tunables.busyBackstopAge) {
        home = SessionScanner.directoryPath(paths.home)
        var roots: [(path: String, key: String)] = []
        for url in [paths.codexDirectory] + [paths.codexEnvironmentDirectory].compactMap({ $0 }) {
            let path = SessionScanner.directoryPath(url)
            let key = RootFolders.resolved(path)
            if !roots.contains(where: { $0.key == key }) { roots.append((path, key)) }
        }
        baseRoots = roots
        self.table = table
        self.quietAge = quietAge
    }

    var processes: any ProcessInspecting { table.processes }

    /// What the last pass read, for tests and measurements.
    var lastStatistics: ScanStatistics { state.withLock { $0.statistics } }

    /// The Codex folders the last pass scanned; empty when no Codex was live.
    var lastRoots: [String] { state.withLock { $0.roots } }

    public func scan(_ context: AgentScanContext) -> AgentProviderResult {
        let now = context.now
        let (entries, tree) = table.pass(at: now)
        return state.withLock { state in
            state.beginPass()
            defer { state.endPass() }
            guard !entries.isEmpty else {
                // No process at all cannot be true: a live Codex went unseen.
                let exists = baseRoots.contains { FileProbe.info(Self.sessions(in: $0.path))?.isDirectory == true }
                return AgentProviderResult(failed: exists)
            }
            return scan(entries: entries, tree: tree, context: context, state: &state)
        }
    }

    private func scan(
        entries: [ProcessEntry], tree: ProcessTree, context: AgentScanContext, state: inout CodexScanState
    ) -> AgentProviderResult {
        let now = context.now
        let excluded = tree.subtrees(of: context.claimedPIDs)
        let instances = entries
            .filter { $0.commandLine == Self.processName && !excluded.contains($0.pid) }
            .filter { process in !tree.ancestors(of: process.pid).contains { tree.names[$0] == Self.processName } }
            .map(\.pid)
            .sorted()
        guard !instances.isEmpty else { return .empty }
        let folders = folders(entries: entries, tree: tree, excluded: excluded, context: context, state: &state)
        state.roots = folders.roots

        var info: [Int32: InstanceInfo] = [:]
        for pid in instances {
            let key = "pid:\(pid)"
            state.seen.insert(key)
            let known = state.instances[key] ?? InstanceInfo(
                start: processes.startTime(pid: pid), cwd: processes.workingDirectory(pid: pid))
            state.instances[key] = known
            info[pid] = known
        }

        // The rollout files each instance holds open; nil for an instance whose files cannot be listed.
        // An instance whose own folder is left unread holds none of the folders scanned.
        var held: [Int32: [String: String]] = [:]
        for pid in instances {
            let roots = folders.refusedPIDs.contains(pid) ? [] : folders.roots
            if let files = heldRollouts(of: pid, tree: tree, roots: roots) { held[pid] = files }
        }
        let unlisted = instances.filter { held[$0] == nil && !folders.refusedPIDs.contains($0) }
        let heldNames = Set(held.values.flatMap(\.keys))

        // Which instance each file belongs to, then what it says.
        var files: [(file: RolloutFile, holder: Int32?)] = []
        for pid in instances {
            for (name, path) in held[pid] ?? [:] {
                guard let stat = FileProbe.info(path), stat.isRegularFile else { continue }
                files.append((RolloutFile(path: path, name: name, stat: stat), pid))
            }
        }
        if !unlisted.isEmpty {
            // A day folder more than a day older than every such process cannot hold a file one of
            // them wrote (the folder date is local, the margin covers time zones and midnight).
            let earliest = unlisted.map { info[$0]?.start ?? .distantPast }.min() ?? .distantPast
            for root in folders.roots {
                files += rolloutFiles(in: root, notBefore: earliest.addingTimeInterval(-86_400), state: &state)
                    .filter { !heldNames.contains($0.name) }.map { ($0, nil) }
            }
        }
        var sessionsByInstance: [Int32: [AgentSession]] = [:]
        var unknownByInstance: [Int32: Int] = [:]
        for (file, holder) in files {
            let candidates = holder.map { [$0] } ?? unlisted.filter { pid in
                if let own = folders.rootOfPID[pid], own != file.root { return false }
                guard let start = info[pid]?.start else { return true }
                return file.stat.modified >= start.addingTimeInterval(-1)
            }
            guard !candidates.isEmpty else { continue }
            guard let rollout = read(file, state: &state) else {
                unknownByInstance[candidates.max { (info[$0]?.start ?? .distantPast) < (info[$1]?.start ?? .distantPast) }!, default: 0] += 1
                continue
            }
            if rollout.isSubagent { continue }
            let owner = candidates.first { info[$0]?.cwd != nil && info[$0]?.cwd == rollout.cwd }
                ?? candidates.max { (info[$0]?.start ?? .distantPast, $0) < (info[$1]?.start ?? .distantPast, $1) }!
            if rollout.isUnknownFormat {
                unknownByInstance[owner, default: 0] += 1
                continue
            }
            guard rollout.recognizedLines > 0 else { continue }  // nothing written yet
            sessionsByInstance[owner, default: []].append(session(
                file: file, rollout: rollout, pid: owner, cwd: info[owner]?.cwd,
                cpuActiveAt: cpuActiveAt(owner, tree: tree, now: now, state: &state), now: now))
        }

        var result = AgentProviderResult()
        result.skippedCodexRoots = folders.skipped
        for pid in instances {
            guard let sessions = sessionsByInstance[pid], !sessions.isEmpty else { continue }
            result.sessions += sessions
            result.uncertainCount += unknownByInstance[pid] ?? 0
            result.claimedPIDs.formUnion(tree.subtrees(of: [pid]))
            // The launcher above the native binary (`node .../codex.js`) is the same tool.
            for ancestor in tree.ancestors(of: pid) {
                guard let name = tree.names[ancestor], ScriptForms.isHost(name) || name.hasPrefix(Self.processName) else { break }
                result.claimedPIDs.insert(ancestor)
            }
        }
        result.sessions.sort { ($0.since, $0.id) < ($1.since, $1.id) }
        return result
    }

    static let processName = "codex"

    static func sessions(in root: String) -> String { SessionScanner.join(root, "sessions") }

    /// The folders to scan this pass and the folder each Codex process names for itself.
    struct CodexFolders {
        var roots: [String]
        var rootOfPID: [Int32: String] = [:]
        /// Processes that name a folder left unread: no file of another folder is theirs.
        var refusedPIDs: Set<Int32> = []
        /// The folders left unread because macOS guards them or they lie outside the home folder.
        var skipped: [String] = []
    }

    private func folders(
        entries: [ProcessEntry], tree: ProcessTree, excluded: Set<Int32>, context: AgentScanContext,
        state: inout CodexScanState
    ) -> CodexFolders {
        let names = ProcessAgentWatcher.recognizedNames(context.settings)
        let matcher = ScriptForms.NameMatcher(names)
        var named: [(pid: Int32, value: String)] = []
        for process in entries.sorted(by: { $0.pid < $1.pid }) where !excluded.contains(process.pid) {
            guard table.tool(of: process, names: names, matcher: matcher) == Self.processName else { continue }
            state.seen.insert("env:\(process.pid)")
            let value: String?
            if let cached = state.environment[process.pid] {
                value = cached.value
            } else {
                value = processes.environmentValue(LastTrackPaths.codexHomeKey, pid: process.pid)
                state.environment[process.pid] = EnvironmentEntry(value: value)
            }
            if let value { named.append((process.pid, value)) }
        }

        var folders = CodexFolders(roots: baseRoots.map(\.path))
        var known = Dictionary(baseRoots.map { ($0.key, $0.path) }, uniquingKeysWith: { first, _ in first })
        for (pid, value) in named {
            guard let path = RootFolders.normalized(value, home: home) else { continue }
            if RootFolders.isGuarded(path, home: home) {
                folders.refusedPIDs.insert(pid)
                if !folders.skipped.contains(path) { folders.skipped.append(path) }
                continue
            }
            let key = RootFolders.resolved(path)
            if let root = known[key] {
                folders.rootOfPID[pid] = root
            } else if folders.roots.count < Tunables.maxClaudeRoots {
                known[key] = path
                folders.roots.append(path)
                folders.rootOfPID[pid] = path
            } else {
                folders.refusedPIDs.insert(pid)
            }
        }
        return folders
    }

    /// File name to path of every rollout file `pid`, or a `codex` process below it (the native
    /// binary under a launcher, a helper), holds open inside the sessions folder of one of `roots`;
    /// nil when the instance's own files cannot be listed. A file elsewhere is never read, whatever
    /// holds it.
    private func heldRollouts(of pid: Int32, tree: ProcessTree, roots: [String]) -> [String: String]? {
        guard let own = processes.openFiles(pid: pid) else { return nil }
        var paths = own
        for child in tree.subtrees(of: [pid]) where child != pid && tree.names[child]?.hasPrefix(Self.processName) == true {
            paths += processes.openFiles(pid: child) ?? []
        }
        var found: [String: String] = [:]
        var prefixes: [String]?
        for path in paths {
            let name = (path as NSString).lastPathComponent
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
            // The kernel reports the resolved path; the folder may be given through a link.
            let accepted = prefixes ?? roots.flatMap { [Self.sessions(in: $0), RootFolders.resolved(Self.sessions(in: $0))] }
                .map { $0.hasSuffix("/") ? $0 : $0 + "/" }
            prefixes = accepted
            guard accepted.contains(where: path.hasPrefix) else { continue }
            found[name] = path
        }
        return found
    }

    private func session(
        file: RolloutFile, rollout: CodexRolloutState, pid: Int32, cwd processCwd: String?, cpuActiveAt: Date?, now: Date
    ) -> AgentSession {
        let status: SessionStatus
        let since: Date
        if let start = rollout.openTurns.values.min() {
            let lastSignOfLife = max(file.stat.modified, cpuActiveAt ?? .distantPast)
            status = now.timeIntervalSince(lastSignOfLife) < quietAge ? .busy : .unknown
            since = start
        } else {
            status = .idle
            since = rollout.lastEndedAt ?? file.stat.modified
        }
        let cwd = rollout.cwd ?? processCwd ?? ""
        let folder = (cwd as NSString).lastPathComponent
        return AgentSession(
            id: rollout.sessionID ?? CodexRolloutState.sessionID(fromFileName: file.name) ?? file.name,
            pid: pid,
            name: folder.isEmpty || folder == "/" ? Self.processName : folder,
            status: status,
            since: since,
            cwd: cwd,
            kind: .codex,
            source: .rollout)
    }

    /// The last time the instance's process tree was active by the shared CPU rule. A CPU that
    /// cannot be read is no sign of life.
    private func cpuActiveAt(_ pid: Int32, tree: ProcessTree, now: Date, state: inout CodexScanState) -> Date? {
        let key = "cpu:\(pid)"
        guard let cpu = tree.subtreeCPU(of: pid, cpu: processes.cpuTime(pid:)) else { return nil }
        if !state.seen.contains(key) {
            state.seen.insert(key)
            var record = state.activity[key] ?? CPUActivity(cpu: cpu, at: now)
            record.observe(cpu: cpu, at: now)
            state.activity[key] = record
        }
        return state.activity[key]?.lastActiveAt
    }

    // MARK: Files

    struct RolloutFile {
        var path: String
        var name: String
        var stat: FileStat
        /// The Codex folder it was found in; empty for a file a process was seen holding open.
        var root = ""
    }

    /// Every `rollout-*.jsonl` under `sessions/YYYY/MM/DD`, skipping the day folders dated before
    /// `notBefore`'s local day (a folder whose name is not a date is walked). Folder listings are
    /// cached and taken again only when the folder's modification time changes (a file was added
    /// or removed); the files of the folders walked are stat'ed on every pass.
    private func rolloutFiles(in root: String, notBefore: Date, state: inout CodexScanState) -> [RolloutFile] {
        let sessionsDirectory = Self.sessions(in: root)
        let calendar = Calendar.current
        let floor = calendar.dateComponents([.year, .month, .day], from: notBefore)
        let floorKey = (floor.year ?? 0) * 10_000 + (floor.month ?? 0) * 100 + (floor.day ?? 0)
        var files: [RolloutFile] = []
        for year in listing(sessionsDirectory, state: &state) {
            if let y = Int(year), y * 10_000 + 1231 < floorKey { continue }
            let yearPath = SessionScanner.join(sessionsDirectory, year)
            for month in listing(yearPath, state: &state) {
                if let y = Int(year), let m = Int(month), y * 10_000 + m * 100 + 31 < floorKey { continue }
                let monthPath = SessionScanner.join(yearPath, month)
                for day in listing(monthPath, state: &state) {
                    if let y = Int(year), let m = Int(month), let d = Int(day), y * 10_000 + m * 100 + d < floorKey { continue }
                    let dayPath = SessionScanner.join(monthPath, day)
                    for name in listing(dayPath, state: &state) where name.hasPrefix("rollout-") && name.hasSuffix(".jsonl") {
                        let path = SessionScanner.join(dayPath, name)
                        state.statistics.statted += 1
                        guard let stat = FileProbe.info(path), stat.isRegularFile else { continue }
                        files.append(RolloutFile(path: path, name: name, stat: stat, root: root))
                    }
                }
            }
        }
        return files
    }

    private func listing(_ directory: String, state: inout CodexScanState) -> [String] {
        state.seen.insert(directory)
        guard let stat = FileProbe.info(directory), stat.isDirectory else {
            state.directories[directory] = nil
            return []
        }
        if let cached = state.directories[directory], cached.modified == stat.modified { return cached.names }
        let names = FileProbe.list(directory).filter { !$0.hasPrefix(".") }.sorted()
        state.directories[directory] = DirectoryEntry(modified: stat.modified, names: names)
        return names
    }

    /// The file's state after reading what was appended since the last pass; nil when it cannot
    /// be opened.
    private func read(_ file: RolloutFile, state: inout CodexScanState) -> CodexRolloutState? {
        state.seen.insert(file.path)
        var entry = state.rollouts[file.path] ?? CodexRolloutState(inode: file.stat.inode)
        if entry.inode != file.stat.inode || file.stat.size < entry.consumed {
            entry = CodexRolloutState(inode: file.stat.inode)
        }
        if file.stat.size > entry.consumed {
            state.statistics.opened.insert(file.path)
            let modified = file.stat.modified
            let outcome = LineReader.read(
                path: file.path, from: entry.consumed, to: file.stat.size, maxLineBytes: CodexLine.maxLineBytes
            ) { line in
                entry.apply(CodexLine.parse(line), fallback: modified)
                return true
            }
            guard let outcome else {
                state.rollouts[file.path] = nil
                return nil
            }
            entry.consumed = outcome.consumed
            state.statistics.bytesRead += outcome.bytesRead
        }
        state.rollouts[file.path] = entry
        return entry
    }
}

struct InstanceInfo: Equatable, Sendable {
    var start: Date?
    var cwd: String?
}

struct DirectoryEntry: Equatable, Sendable {
    var modified: Date
    var names: [String]
}

struct CodexScanState: Sendable {
    var rollouts: [String: CodexRolloutState] = [:]
    var directories: [String: DirectoryEntry] = [:]
    var instances: [String: InstanceInfo] = [:]
    var activity: [String: CPUActivity] = [:]
    /// `CODEX_HOME` per live Codex pid, forgotten when the process is gone.
    var environment: [Int32: EnvironmentEntry] = [:]
    var roots: [String] = []
    var seen: Set<String> = []
    var statistics = ScanStatistics()

    mutating func beginPass() {
        seen.removeAll(keepingCapacity: true)
        statistics = ScanStatistics()
        roots = []
    }

    mutating func endPass() {
        rollouts = rollouts.filter { seen.contains($0.key) }
        directories = directories.filter { seen.contains($0.key) }
        instances = instances.filter { seen.contains($0.key) }
        activity = activity.filter { seen.contains($0.key) }
        environment = environment.filter { seen.contains("env:\($0.key)") }
    }
}
