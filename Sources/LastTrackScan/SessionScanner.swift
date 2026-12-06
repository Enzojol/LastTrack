import LastTrackCore
import Foundation

/// Reads Claude Code's own files under `paths.claudeDirectory` into a `Snapshot`.
///
/// Rules (see the spec, "How working agents are found", and research/local-state.md):
/// - Sessions: `sessions/*.json` only (never the sibling `.key` files). A file is kept only when
///   `processes.isClaude(pid:procStart:)` holds, which drops files left behind by a crash and pids
///   reused by another program. A malformed file is skipped. Live files sharing a `sessionId` are
///   merged into one session (see `merge`), their background shells summed. A `<pid>.json` that
///   does not parse, from a pid that still passes `isClaude`, counts as unrecognized (it may be
///   working). A sessions folder that exists but cannot be read, or an empty process table while
///   a session is idle or unknown, marks the snapshot `scanFailed`.
/// - Name, first found: the latest `custom-title` line of `projects/*/<sessionId>.jsonl` (a user
///   rename); `name` when a person gave it (`nameSource` absent, `user` or `peer`); the latest
///   `ai-title` line; `name` of any other source (the derived `<cwd>-<n>`); the last path
///   component of `cwd`. The transcript is read incrementally: only bytes appended since the
///   previous scan are read, and only short title lines are parsed. Titles never go into logs.
/// - Agent-tool subagent (`<sessionId>/subagents/agent-<id>.meta.json`): running while its meta
///   has neither `finished: true` nor `stoppedByUser: true` (the latter is removed on resume).
/// - Workflow agent (`subagents/workflows/wf_<run>/`): running while the run has no
///   `<sessionId>/workflows/wf_<run>.json` summary and the journal has `started` without `result`
///   or `failed` for it (a `failed` ends that agent id only; see `JournalCacheEntry.apply`).
///   Workflow metas have no `finished` field. A completed run can hold agents that started
///   and never got a result (cancelled or failed): the summary file alone settles it.
/// - Every child: dropped when its `.jsonl` was last written before the session process started
///   (it belongs to an earlier process of a resumed session, so it cannot be running), or when it
///   has been silent for `staleAfter` while the session is not `busy`. Both checks use `stat` only;
///   a meta or journal is opened afterwards, and only when it changed since the previous scan.
/// - A child's `since` is the first timestamp of its `.jsonl`, else that file's creation time.
/// - `suspended`: the session's process (the merged group's chosen member) is stopped
///   (`isStopped`). Still listed with its children and shells; it holds off the shutdown but
///   keeps nothing awake.
/// - `backgroundShellCount`: processes whose command line holds `/.claude/shell-snapshots/` and
///   whose ancestor chain reaches the session pid; a forked copy of a counted shell is not counted again.
/// - `idleShellCount`: of those, the shells whose subtree (`cpuTime`, user + system) has not grown
///   by more than `Tunables.shellActivityCPU` within `Tunables.shellActivityWindow` for `staleAfter`,
///   while the session is not busy. Idle shells keep the session listed and hold off the shutdown,
///   but do not keep the Mac awake (an idle `npm run dev` would otherwise hold it for ever).
/// - `stalled` (busy backstop): the session says busy, but for `busyBackstopAfter` the processes
///   below the session process (its shells, tools and helpers, by the same CPU rule as the shells)
///   have not been active and its transcript has not changed size. The session process's own CPU
///   is left out: an interactive session redraws its terminal while it waits on a hung request,
///   which alone passes the rule. Counted from when this scanner first saw the busy stretch, so a
///   fresh launch never calls an old session stalled at once. A session process whose CPU cannot
///   be read never makes a session stalled. A stalled session is uncertain: it keeps nothing
///   awake and holds the end action off (`AgentSession.isUncertain`).
/// - `profile`: the scanned folder's last path component (".claude"); `Snapshot.claudeRoots`
///   names the folder.
///
/// Thread safe: scans are serialized on an internal lock that also guards the caches.
public final class SessionScanner: Sendable {
    public let paths: LastTrackPaths
    public let processes: any ProcessInspecting
    public let clock: any WallClock
    public let staleAfter: TimeInterval
    public let busyBackstopAfter: TimeInterval

    private let state = Locked(ScanState())

    public init(
        paths: LastTrackPaths,
        processes: any ProcessInspecting,
        clock: any WallClock = SystemWallClock(),
        staleAfter: TimeInterval = Tunables.staleSubagentAge,
        busyBackstopAfter: TimeInterval = Tunables.busyBackstopAge
    ) {
        self.paths = paths
        self.processes = processes
        self.clock = clock
        self.staleAfter = staleAfter
        self.busyBackstopAfter = busyBackstopAfter
    }

    public func scan() -> Snapshot {
        let now = clock.now()
        return state.withLock { state -> Snapshot in
            state.beginPass()
            state.passAt = now
            defer { state.endPass() }
            return scanSessions(now: now, state: &state)
        }
    }

    /// What the last scan read, for tests and measurements.
    var lastStatistics: ScanStatistics { state.withLock { $0.statistics } }

    /// The process table the last scan listed, and when (nil when it listed none: no live session
    /// file). The providers of the same pass reuse it instead of listing the table again: its
    /// command lines are short names except under the live sessions, which they skip anyway.
    var lastProcessTable: (at: Date, table: [ProcessEntry])? { state.withLock { $0.processTable } }

    /// The live Claude processes whose session file the last scan could not understand, and when.
    /// They are already counted as uncertain: the process-only watcher must not list them again.
    var lastUnrecognizedPIDs: (at: Date, pids: Set<Int32>) { state.withLock { ($0.passAt, $0.unrecognizedPIDs) } }

    // MARK: Sessions

    private var claudeDirectoryPath: String { Self.directoryPath(paths.claudeDirectory) }
    /// What a row shows when sessions from several Claude folders are present.
    var profile: String { Self.profileName(claudeDirectoryPath) }
    private var sessionsPath: String { Self.directoryPath(paths.claudeSessions) }
    private var projectsPath: String { Self.directoryPath(paths.claudeProjects) }

    private func scanSessions(now: Date, state: inout ScanState) -> Snapshot {
        let live = liveSessionFiles()
        state.unrecognizedPIDs = live.unrecognizedPIDs
        let files = live.files
        guard !files.isEmpty else {
            return Snapshot(
                takenAt: now, sessions: [], unrecognizedSessionCount: live.unrecognized, scanFailed: live.failed,
                claudeRoots: [claudeDirectoryPath])
        }

        // argv only under the live sessions: the shells counted below are all there.
        let table = processes.listProcesses(argumentsUnder: Set(files.map(\.file.pid)))
        state.processTable = (now, table)
        // No process at all cannot be true (this very scan runs in one): the shells under an idle
        // or unknown session, which would be its only sign of work, went unseen.
        let blindToShells = table.isEmpty && files.contains { $0.file.status == .idle || $0.file.status == .unknown }
        let shells = ShellCounter.shells(
            table,
            sessionPIDs: Set(files.map(\.file.pid)),
            markers: ShellCounter.markers(claudeDirectory: claudeDirectoryPath)
        )
        let processChildren = ShellCounter.childrenMap(table)
        let commandLines = Dictionary(table.map { ($0.pid, $0.commandLine) }, uniquingKeysWith: { first, _ in first })

        // Several live processes can share a sessionId (a resumed session still open elsewhere):
        // one row each, merged so the busy one is never hidden behind an idle one.
        let groups = Dictionary(grouping: files, by: \.file.sessionID)
        var sessions: [AgentSession] = []
        for (_, members) in groups.sorted(by: { $0.key < $1.key }) {
            let (file, fileStat) = Self.merge(members)
            let transcript = locateTranscript(file, state: &state)
            let titles = transcript.flatMap { latestTitles(path: $0, state: &state) }
            let sessionDirectory = transcript.map { String($0.dropLast(".jsonl".count)) }
                ?? Self.join(projectsPath, LastTrackPaths.projectFolderName(forCwd: file.cwd), file.sessionID)

            var children = agentToolChildren(sessionDirectory: sessionDirectory, session: file, now: now, state: &state)
            children += workflowChildren(sessionDirectory: sessionDirectory, session: file, now: now, state: &state)
            children.sort { ($0.since, $0.id) < ($1.since, $1.id) }

            // Every shell's activity is tracked on every scan, busy or not, so the record is whole
            // when the session goes idle. A busy session counts all its shells.
            let shellPIDs = members.flatMap { shells[$0.file.pid] ?? [] }
            let activeShells = shellPIDs.filter { shell in
                trackShell(
                    shell, commandLine: commandLines[shell] ?? "", children: processChildren, now: now, state: &state)
            }.count

            let stalled = file.status == .busy && isStalled(
                sessionID: file.sessionID, pids: members.map(\.file.pid).sorted(), statusSince: file.statusUpdatedAt,
                transcriptSize: transcript.flatMap { FileProbe.info($0)?.size }, children: processChildren,
                now: now, state: &state)

            var since = file.statusUpdatedAt ?? file.updatedAt ?? file.startedAt ?? fileStat.modified
            if file.status == .idle || file.status == .unknown, let earliest = children.first?.since {
                // Idle but working through children: the stretch of work began with the oldest one.
                since = earliest
            }

            sessions.append(AgentSession(
                id: file.sessionID,
                pid: file.pid,
                name: Self.displayName(file, titles: titles),
                status: file.status,
                since: since,
                cwd: file.cwd,
                waitingFor: file.status == .waiting ? file.waitingFor : nil,
                entrypoint: file.entrypoint,
                backgroundShellCount: shellPIDs.count,
                children: children,
                suspended: processes.isStopped(pid: file.pid),
                idleShellCount: file.status == .busy ? 0 : shellPIDs.count - activeShells,
                kind: .claudeCode,
                source: .sessionFile,
                profile: profile,
                stalled: stalled
            ))
        }
        return Snapshot(
            takenAt: now, sessions: sessions.sorted { ($0.since, $0.pid) < ($1.since, $1.pid) },
            unrecognizedSessionCount: live.unrecognized, scanFailed: live.failed || blindToShells,
            claudeRoots: [claudeDirectoryPath])
    }

    /// Every live session file, several per sessionId possibly; the live Claude processes whose
    /// file could not be parsed; and whether the folder itself could not be read.
    private func liveSessionFiles() -> (
        files: [(file: SessionFile, stat: FileStat)], unrecognized: Int, unrecognizedPIDs: Set<Int32>, failed: Bool
    ) {
        let listing = FileProbe.listing(sessionsPath)
        var live: [(file: SessionFile, stat: FileStat)] = []
        var unrecognized: Set<Int32> = []
        for entry in listing.names where entry.hasSuffix(".json") {
            let path = Self.join(sessionsPath, entry)
            let namePID = Int32(entry.dropLast(".json".count))
            guard let info = FileProbe.info(path), info.isRegularFile,
                  let data = FileProbe.readSmallFile(path)
            else { continue }
            guard let file = SessionFile.parse(data, fallbackPID: namePID) else {
                // A format we do not know, from a process that is still a live Claude Code (the
                // binary check and the start time rule out a stale file and a reused pid).
                if let pid = namePID, pid > 0,
                   processes.isClaude(pid: pid, procStart: SessionFile.rawProcStart(data)) {
                    unrecognized.insert(pid)
                }
                continue
            }
            guard processes.isClaude(pid: file.pid, procStart: file.procStart) else { continue }
            live.append((file, info))
        }
        if case .failed = listing { return (live, unrecognized.count, unrecognized, true) }
        return (live.sorted { $0.file.pid < $1.file.pid }, unrecognized.count, unrecognized, false)
    }

    /// One file standing for the group: the most active member (busy > unknown > waiting > idle,
    /// then the newest status) gives status, waitingFor, pid, entrypoint, name and `since`; the
    /// process start is the group's earliest, so a child written since any member started is kept.
    /// An unknown member may be working: it outranks idle and waiting so the group stays uncertain
    /// and keeps holding off the shutdown.
    static func merge(_ members: [(file: SessionFile, stat: FileStat)]) -> (file: SessionFile, stat: FileStat) {
        func rank(_ status: SessionStatus) -> Int {
            switch status {
            case .busy: 3
            case .unknown: 2
            case .waiting: 1
            case .idle: 0
            }
        }
        guard var chosen = members.max(by: { a, b in
            (rank(a.file.status), a.file.statusUpdatedAt ?? .distantPast, b.file.pid)
                < (rank(b.file.status), b.file.statusUpdatedAt ?? .distantPast, a.file.pid)
        }) else { preconditionFailure("a group is never empty") }
        guard members.count > 1 else { return chosen }
        chosen.file.startedAt = members.compactMap(\.file.startedAt).min()
        return chosen
    }

    // MARK: Background shell activity

    /// Records the CPU used by `shell` and its descendants and answers whether it counts as
    /// active: it used more than `Tunables.shellActivityCPU` seconds within a window of
    /// `Tunables.shellActivityWindow` at some point in the last `staleAfter`. A shell seen for the
    /// first time, or whose CPU cannot be read at all, is active.
    private func trackShell(
        _ shell: Int32, commandLine: String, children: [Int32: [Int32]], now: Date, state: inout ScanState
    ) -> Bool {
        let key = "shell:\(shell)"
        state.seen.insert(key)
        guard let cpu = ShellCounter.subtreeCPU(of: shell, children: children, cpu: processes.cpuTime(pid:)) else {
            state.shellActivity[key] = ShellActivity(commandLine: commandLine, activity: CPUActivity(cpu: 0, at: now))
            return true
        }
        var activity = state.shellActivity[key]
        if activity?.commandLine != commandLine { activity = nil }  // a reused pid is another shell
        var record = activity ?? ShellActivity(commandLine: commandLine, activity: CPUActivity(cpu: cpu, at: now))
        record.activity.observe(cpu: cpu, at: now)
        state.shellActivity[key] = record
        return record.activity.isActive(at: now, within: staleAfter)
    }

    // MARK: Busy backstop

    /// Records the busy stretch's activity and answers whether it has gone quiet for
    /// `busyBackstopAfter` (see the type's documentation).
    private func isStalled(
        sessionID: String, pids: [Int32], statusSince: Date?, transcriptSize: Int64?, children: [Int32: [Int32]],
        now: Date, state: inout ScanState
    ) -> Bool {
        let key = "busy:\(sessionID)"
        // Only the descendants count; the session process must still be readable (alive, ours).
        let readable = pids.filter { processes.cpuTime(pid: $0) != nil }
        guard !readable.isEmpty else { return false }
        state.seen.insert(key)
        let cpu = readable
            .flatMap { children[$0] ?? [] }
            .compactMap { ShellCounter.subtreeCPU(of: $0, children: children, cpu: processes.cpuTime(pid:)) }
            .reduce(0, +)
        var record: BusyWatch
        if let previous = state.busyWatch[key], previous.pids == pids, previous.statusSince == statusSince {
            record = previous
            record.activity.observe(cpu: cpu, at: now)
            if record.transcriptSize != transcriptSize {
                record.transcriptSize = transcriptSize
                record.activity.lastActiveAt = max(record.activity.lastActiveAt, now)
            }
        } else {
            // A new busy stretch, or other processes: start counting now.
            record = BusyWatch(pids: pids, statusSince: statusSince, transcriptSize: transcriptSize, activity: CPUActivity(cpu: cpu, at: now))
        }
        state.busyWatch[key] = record
        return !record.activity.isActive(at: now, within: busyBackstopAfter)
    }

    // MARK: Transcript and title

    private func locateTranscript(_ file: SessionFile, state: inout ScanState) -> String? {
        let fileName = "\(file.sessionID).jsonl"
        let cacheKey = "session:\(file.sessionID)"
        state.seen.insert(cacheKey)
        if let cached = state.transcriptPaths[file.sessionID], FileProbe.info(cached)?.isRegularFile == true {
            return cached
        }
        let preferred = Self.join(projectsPath, LastTrackPaths.projectFolderName(forCwd: file.cwd), fileName)
        var found: String?
        if FileProbe.info(preferred)?.isRegularFile == true {
            found = preferred
        } else {
            // The session may have changed directory after its transcript folder was named.
            for folder in FileProbe.list(projectsPath) {
                let candidate = Self.join(projectsPath, folder, fileName)
                if FileProbe.info(candidate)?.isRegularFile == true {
                    found = candidate
                    break
                }
            }
        }
        state.transcriptPaths[file.sessionID] = found
        return found
    }

    /// The session's name, in the order given in the type's documentation.
    static func displayName(_ file: SessionFile, titles: TitleCacheEntry?) -> String {
        titles?.customTitle ?? file.userGivenName ?? titles?.title ?? file.name
            ?? fallbackName(cwd: file.cwd, sessionID: file.sessionID)
    }

    /// The latest `ai-title` and `custom-title` of the transcript, read in one incremental pass.
    private func latestTitles(path: String, state: inout ScanState) -> TitleCacheEntry? {
        guard let info = FileProbe.info(path), info.isRegularFile else { return nil }
        state.seen.insert(path)
        var entry = state.titles[path] ?? TitleCacheEntry(inode: info.inode, consumed: 0)
        if entry.inode != info.inode || info.size < entry.consumed {
            entry = TitleCacheEntry(inode: info.inode, consumed: 0)
        }
        if info.size > entry.consumed {
            state.statistics.opened.insert(path)
            var latestAI = entry.title
            var latestCustom = entry.customTitle
            let outcome = LineReader.read(
                path: path, from: entry.consumed, to: info.size,
                maxLineBytes: TranscriptLine.aiTitleMaxLineBytes
            ) { line in
                switch TranscriptLine.title(line) {
                case .ai(let title): latestAI = title
                case .custom(let title): latestCustom = title
                case nil: break
                }
                return true
            }
            if let outcome {
                entry.consumed = outcome.consumed
                entry.title = latestAI
                entry.customTitle = latestCustom
                state.statistics.bytesRead += outcome.bytesRead
            }
        }
        state.titles[path] = entry
        return entry
    }

    // MARK: Children

    private func agentToolChildren(
        sessionDirectory: String, session: SessionFile, now: Date, state: inout ScanState
    ) -> [AgentChild] {
        let directory = Self.join(sessionDirectory, "subagents")
        var children: [AgentChild] = []
        for entry in FileProbe.list(directory) where entry.hasPrefix("agent-") && entry.hasSuffix(".meta.json") {
            let id = String(entry.dropFirst("agent-".count).dropLast(".meta.json".count))
            guard !id.isEmpty else { continue }
            let metaPath = Self.join(directory, entry)
            let logPath = Self.join(directory, "agent-\(id).jsonl")
            let metaStat = FileProbe.info(metaPath)
            let logStat = FileProbe.info(logPath)
            guard isActive(lastWrite: logStat?.modified ?? metaStat?.modified, session: session, now: now),
                  let meta = agentMeta(path: metaPath, info: metaStat, state: &state),
                  !meta.isDone
            else { continue }
            children.append(AgentChild(
                id: id,
                name: meta.description ?? meta.agentType ?? id,
                kind: .agent,
                since: startTime(logPath: logPath, info: logStat, fallback: metaStat?.created, state: &state) ?? now
            ))
        }
        return children
    }

    private func workflowChildren(
        sessionDirectory: String, session: SessionFile, now: Date, state: inout ScanState
    ) -> [AgentChild] {
        let runsDirectory = Self.join(sessionDirectory, "subagents", "workflows")
        let summariesDirectory = Self.join(sessionDirectory, "workflows")
        var children: [AgentChild] = []
        for run in FileProbe.list(runsDirectory) where run.hasPrefix("wf_") {
            let runDirectory = Self.join(runsDirectory, run)
            let journalPath = Self.join(runDirectory, "journal.jsonl")
            // The summary is written when the run ends; whatever it left unfinished is not running.
            // A resumed run keeps the summary of its first completion while its journal moves on:
            // a journal written after the summary means the run is live again.
            if let summary = FileProbe.info(Self.join(summariesDirectory, "\(run).json")) {
                let resumed = FileProbe.info(journalPath).map { $0.modified > summary.modified.addingTimeInterval(5) } ?? false
                if !resumed { continue }
            }
            guard let journalStat = FileProbe.info(journalPath), journalStat.isRegularFile,
                  let journal = journalState(path: journalPath, info: journalStat, state: &state)
            else { continue }

            for agent in journal.started where !journal.isFinished(agent) {
                let metaPath = Self.join(runDirectory, "agent-\(agent.id).meta.json")
                let logPath = Self.join(runDirectory, "agent-\(agent.id).jsonl")
                let logStat = FileProbe.info(logPath)
                let metaStat = logStat == nil ? FileProbe.info(metaPath) : nil
                let lastWrite = logStat?.modified ?? metaStat?.modified ?? journalStat.modified
                guard isActive(lastWrite: lastWrite, session: session, now: now) else { continue }

                var label = agent.label
                var phase = agent.phase
                if label == nil || phase == nil,
                   let meta = agentMeta(path: metaPath, info: metaStat ?? FileProbe.info(metaPath), state: &state) {
                    label = label ?? meta.description
                    phase = phase ?? meta.workflowPhase
                }
                let fallback = metaStat?.created ?? journalStat.created
                children.append(AgentChild(
                    id: agent.id,
                    name: label ?? agent.id,
                    kind: .workflow,
                    phase: phase,
                    since: startTime(logPath: logPath, info: logStat, fallback: fallback, state: &state) ?? now
                ))
            }
        }
        return children
    }

    private func isActive(lastWrite: Date?, session: SessionFile, now: Date) -> Bool {
        guard let lastWrite else { return true }
        if let processStart = session.startedAt, lastWrite < processStart.addingTimeInterval(-1) {
            return false
        }
        if session.status != .busy, now.timeIntervalSince(lastWrite) > staleAfter {
            return false
        }
        return true
    }

    private func agentMeta(path: String, info: FileStat?, state: inout ScanState) -> AgentMeta? {
        guard let info, info.isRegularFile else { return nil }
        state.seen.insert(path)
        if let cached = state.metas[path], cached.size == info.size, cached.modified == info.modified {
            return cached.meta
        }
        state.statistics.opened.insert(path)
        let data = FileProbe.readSmallFile(path)
        state.statistics.bytesRead += data?.count ?? 0
        let meta = data.flatMap(AgentMeta.parse)
        state.metas[path] = MetaCacheEntry(size: info.size, modified: info.modified, meta: meta)
        return meta
    }

    private func journalState(path: String, info: FileStat, state: inout ScanState) -> JournalCacheEntry? {
        state.seen.insert(path)
        var entry = state.journals[path] ?? JournalCacheEntry(inode: info.inode)
        if entry.inode != info.inode || info.size < entry.consumed {
            entry = JournalCacheEntry(inode: info.inode)
        }
        if info.size > entry.consumed {
            state.statistics.opened.insert(path)
            let outcome = LineReader.read(
                path: path, from: entry.consumed, to: info.size, maxLineBytes: JournalCacheEntry.maxLineBytes
            ) { line in
                if let event = JournalEvent.parse(line) { entry.apply(event) }
                return true
            }
            guard let outcome else { return nil }
            entry.consumed = outcome.consumed
            state.statistics.bytesRead += outcome.bytesRead
        }
        state.journals[path] = entry
        return entry
    }

    private func startTime(logPath: String, info: FileStat?, fallback: Date?, state: inout ScanState) -> Date? {
        guard let info, info.isRegularFile else { return fallback }
        state.seen.insert(logPath)
        if let cached = state.firstTimestamps[logPath], cached.inode == info.inode,
           cached.date != nil || cached.size == info.size {
            return cached.date ?? info.created
        }
        state.statistics.opened.insert(logPath)
        var found: Date?
        var linesSeen = 0
        let outcome = LineReader.read(
            path: logPath, from: 0, to: min(info.size, FirstTimestampEntry.maxBytes),
            maxLineBytes: Int(FirstTimestampEntry.maxBytes)
        ) { line in
            linesSeen += 1
            found = TranscriptLine.timestamp(line)
            return found == nil && linesSeen < FirstTimestampEntry.maxLines
        }
        state.statistics.bytesRead += outcome?.bytesRead ?? 0
        state.firstTimestamps[logPath] = FirstTimestampEntry(inode: info.inode, size: info.size, date: found)
        return found ?? info.created
    }

    // MARK: Helpers

    static func directoryPath(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    static func join(_ base: String, _ components: String...) -> String {
        components.reduce(base) { $0.hasSuffix("/") ? $0 + $1 : $0 + "/" + $1 }
    }

    /// The last path component of a Claude folder (".claude", ".claude-work").
    static func profileName(_ directory: String) -> String {
        let last = (directory as NSString).lastPathComponent
        return last.isEmpty ? directory : last
    }

    static func fallbackName(cwd: String, sessionID: String) -> String {
        let last = (cwd as NSString).lastPathComponent
        if !last.isEmpty, last != "/" { return last }
        return "session \(sessionID.prefix(8))"
    }
}

// MARK: Background shells

enum ShellCounter {
    static let marker = "/.claude/shell-snapshots/"

    /// The spec's marker, plus the configured Claude folder when it is not `~/.claude`.
    static func markers(claudeDirectory: String) -> [String] {
        let custom = claudeDirectory + "/shell-snapshots/"
        return custom.hasSuffix(marker) ? [marker] : [marker, custom]
    }

    /// Number of shell-snapshot processes per session pid (see `shells`).
    static func count(_ table: [ProcessEntry], sessionPIDs: Set<Int32>, markers: [String] = [marker]) -> [Int32: Int] {
        shells(table, sessionPIDs: sessionPIDs, markers: markers).mapValues(\.count)
    }

    /// Children of every pid in the table.
    static func childrenMap(_ table: [ProcessEntry]) -> [Int32: [Int32]] {
        var children: [Int32: [Int32]] = [:]
        for process in table where process.pid != process.parentPID {
            children[process.parentPID, default: []].append(process.pid)
        }
        return children
    }

    /// CPU seconds of `root` and every descendant whose time could be read; nil when none could.
    /// Bounded, and cycles in a stale table cannot loop.
    static func subtreeCPU(of root: Int32, children: [Int32: [Int32]], cpu: (Int32) -> TimeInterval?) -> TimeInterval? {
        var total: TimeInterval = 0
        var known = false
        var pending = [root]
        var visited = Set<Int32>()
        while let pid = pending.popLast(), visited.count < 1024 {
            guard visited.insert(pid).inserted else { continue }
            if let seconds = cpu(pid) {
                total += seconds
                known = true
            }
            pending += children[pid] ?? []
        }
        return known ? total : nil
    }

    /// Shell-snapshot processes per session pid, sorted. Pipelines fork copies of the tool shell
    /// with the same command line, so a match below another match is part of it and is not counted.
    static func shells(_ table: [ProcessEntry], sessionPIDs: Set<Int32>, markers: [String] = [marker]) -> [Int32: [Int32]] {
        guard !sessionPIDs.isEmpty else { return [:] }
        var parent: [Int32: Int32] = [:]
        var shells = Set<Int32>()
        for process in table {
            parent[process.pid] = process.parentPID
            if markers.contains(where: process.commandLine.contains) { shells.insert(process.pid) }
        }
        var found: [Int32: [Int32]] = [:]
        for shell in shells.sorted() {
            var current = parent[shell]
            var steps = 0
            while let pid = current, pid > 1, steps < 64 {
                if sessionPIDs.contains(pid) {
                    found[pid, default: []].append(shell)
                    break
                }
                if shells.contains(pid) { break }
                current = parent[pid]
                steps += 1
            }
        }
        return found
    }
}

// MARK: Caches

struct ScanStatistics: Equatable, Sendable {
    var bytesRead = 0
    /// Every file the scan opened (session files excluded).
    var opened: Set<String> = []
    /// Files the Codex reader stat'ed while walking the day folders.
    var statted = 0
}

struct TitleCacheEntry: Equatable, Sendable {
    var inode: UInt64
    var consumed: Int64
    /// Latest non-empty `aiTitle`.
    var title: String?
    /// Latest non-empty `customTitle` (a user rename).
    var customTitle: String?
}

struct MetaCacheEntry: Equatable, Sendable {
    var size: Int64
    var modified: Date
    var meta: AgentMeta?
}

struct FirstTimestampEntry: Equatable, Sendable {
    static let maxBytes: Int64 = 8 << 20
    static let maxLines = 5
    var inode: UInt64
    var size: Int64
    var date: Date?
}

struct JournalCacheEntry: Equatable, Sendable {
    static let maxLineBytes = 16 << 20

    struct StartedAgent: Equatable, Sendable {
        var id: String
        var key: String?
        var label: String?
        var phase: String?
    }

    var inode: UInt64
    var consumed: Int64 = 0
    var started: [StartedAgent] = []
    var startedIndex: [String: Int] = [:]
    var finishedIDs: Set<String> = []
    var finishedKeys: Set<String> = []

    /// A `result` settles both its agent and its key. A `failed` settles its agent only: the
    /// workflow retries a failed key under the same key, so the key must stay open. A `started`
    /// reopens its key, so a later attempt is listed even after a `result` for that key; the
    /// agents that key had already settled stay settled.
    mutating func apply(_ event: JournalEvent) {
        switch event.kind {
        case .started:
            guard let id = event.agentID else { return }
            if let key = event.key, finishedKeys.remove(key) != nil {
                for agent in started where agent.key == key { finishedIDs.insert(agent.id) }
            }
            let agent = StartedAgent(id: id, key: event.key, label: event.label, phase: event.phase)
            if let index = startedIndex[id] {
                started[index] = agent
            } else {
                startedIndex[id] = started.count
                started.append(agent)
            }
        case .result:
            if let id = event.agentID { finishedIDs.insert(id) }
            if let key = event.key { finishedKeys.insert(key) }
        case .failed:
            if let id = event.agentID { finishedIDs.insert(id) }
        case .other:
            break
        }
    }

    func isFinished(_ agent: StartedAgent) -> Bool {
        finishedIDs.contains(agent.id) || agent.key.map(finishedKeys.contains) == true
    }
}

/// CPU record of one background shell, keyed `shell:<pid>`.
struct ShellActivity: Equatable, Sendable {
    /// Guards against a reused pid.
    var commandLine: String
    var activity: CPUActivity
}

/// Busy backstop record of one session, keyed `busy:<sessionId>`.
struct BusyWatch: Equatable, Sendable {
    /// The processes measured; another set is another stretch.
    var pids: [Int32]
    /// `statusUpdatedAt` of the busy stretch being watched.
    var statusSince: Date?
    var transcriptSize: Int64?
    var activity: CPUActivity
}

struct ScanState: Sendable {
    var shellActivity: [String: ShellActivity] = [:]
    var busyWatch: [String: BusyWatch] = [:]
    var processTable: (at: Date, table: [ProcessEntry])?
    var passAt = Date.distantPast
    var unrecognizedPIDs: Set<Int32> = []
    var titles: [String: TitleCacheEntry] = [:]
    var metas: [String: MetaCacheEntry] = [:]
    var journals: [String: JournalCacheEntry] = [:]
    var firstTimestamps: [String: FirstTimestampEntry] = [:]
    var transcriptPaths: [String: String] = [:]
    var seen: Set<String> = []
    var statistics = ScanStatistics()

    mutating func beginPass() {
        seen.removeAll(keepingCapacity: true)
        statistics = ScanStatistics()
        processTable = nil
        unrecognizedPIDs = []
    }

    /// Forgets whatever the pass did not touch, so ended sessions and finished runs free their entries.
    mutating func endPass() {
        titles = titles.filter { seen.contains($0.key) }
        metas = metas.filter { seen.contains($0.key) }
        journals = journals.filter { seen.contains($0.key) }
        firstTimestamps = firstTimestamps.filter { seen.contains($0.key) }
        transcriptPaths = transcriptPaths.filter { seen.contains("session:\($0.key)") }
        shellActivity = shellActivity.filter { seen.contains($0.key) }
        busyWatch = busyWatch.filter { seen.contains($0.key) }
    }
}
