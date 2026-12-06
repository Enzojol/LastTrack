import AgentWakeCore
import Foundation
import Synchronization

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
/// - Name: latest `ai-title` line of `projects/*/<sessionId>.jsonl`, else `name`, else the last
///   path component of `cwd`. The transcript is read incrementally: only bytes appended since the
///   previous scan are read, and only short `ai-title` lines are parsed.
/// - Agent-tool subagent (`<sessionId>/subagents/agent-<id>.meta.json`): running while its meta
///   lacks `finished: true`.
/// - Workflow agent (`subagents/workflows/wf_<run>/`): running while the run has no
///   `<sessionId>/workflows/wf_<run>.json` summary and the journal has `started` without `result`
///   for it. Workflow metas have no `finished` field. A completed run can hold agents that started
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
///
/// Thread safe: scans are serialized on an internal lock that also guards the caches.
public final class SessionScanner: Sendable {
    public let paths: AgentWakePaths
    public let processes: any ProcessInspecting
    public let clock: any WallClock
    public let staleAfter: TimeInterval

    private let state = Mutex(ScanState())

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
        let now = clock.now()
        return state.withLock { state -> Snapshot in
            state.beginPass()
            defer { state.endPass() }
            return scanSessions(now: now, state: &state)
        }
    }

    /// What the last scan read, for tests and measurements.
    var lastStatistics: ScanStatistics { state.withLock { $0.statistics } }

    // MARK: Sessions

    private var claudeDirectoryPath: String { Self.directoryPath(paths.claudeDirectory) }
    private var sessionsPath: String { Self.directoryPath(paths.claudeSessions) }
    private var projectsPath: String { Self.directoryPath(paths.claudeProjects) }

    private func scanSessions(now: Date, state: inout ScanState) -> Snapshot {
        let live = liveSessionFiles()
        let files = live.files
        guard !files.isEmpty else {
            return Snapshot(takenAt: now, sessions: [], unrecognizedSessionCount: live.unrecognized, scanFailed: live.failed)
        }

        let table = processes.listProcesses()
        // No process at all cannot be true (this very scan runs in one): the shells under an idle
        // or unknown session, which would be its only sign of work, went unseen.
        let blindToShells = table.isEmpty && files.contains { $0.file.status == .idle || $0.file.status == .unknown }
        let shells = ShellCounter.count(
            table,
            sessionPIDs: Set(files.map(\.file.pid)),
            markers: ShellCounter.markers(claudeDirectory: claudeDirectoryPath)
        )

        // Several live processes can share a sessionId (a resumed session still open elsewhere):
        // one row each, merged so the busy one is never hidden behind an idle one.
        let groups = Dictionary(grouping: files, by: \.file.sessionID)
        var sessions: [AgentSession] = []
        for (_, members) in groups.sorted(by: { $0.key < $1.key }) {
            let (file, fileStat) = Self.merge(members)
            let transcript = locateTranscript(file, state: &state)
            let title = transcript.flatMap { latestTitle(path: $0, state: &state) }
            let sessionDirectory = transcript.map { String($0.dropLast(".jsonl".count)) }
                ?? Self.join(projectsPath, AgentWakePaths.projectFolderName(forCwd: file.cwd), file.sessionID)

            var children = agentToolChildren(sessionDirectory: sessionDirectory, session: file, now: now, state: &state)
            children += workflowChildren(sessionDirectory: sessionDirectory, session: file, now: now, state: &state)
            children.sort { ($0.since, $0.id) < ($1.since, $1.id) }

            var since = file.statusUpdatedAt ?? file.updatedAt ?? file.startedAt ?? fileStat.modified
            if file.status == .idle || file.status == .unknown, let earliest = children.first?.since {
                // Idle but working through children: the stretch of work began with the oldest one.
                since = earliest
            }

            sessions.append(AgentSession(
                id: file.sessionID,
                pid: file.pid,
                name: title ?? file.name ?? Self.fallbackName(cwd: file.cwd, sessionID: file.sessionID),
                status: file.status,
                since: since,
                cwd: file.cwd,
                waitingFor: file.status == .waiting ? file.waitingFor : nil,
                entrypoint: file.entrypoint,
                backgroundShellCount: members.reduce(0) { $0 + (shells[$1.file.pid] ?? 0) },
                children: children,
                suspended: processes.isStopped(pid: file.pid)
            ))
        }
        return Snapshot(
            takenAt: now, sessions: sessions.sorted { ($0.since, $0.pid) < ($1.since, $1.pid) },
            unrecognizedSessionCount: live.unrecognized, scanFailed: live.failed || blindToShells)
    }

    /// Every live session file, several per sessionId possibly; the live Claude processes whose
    /// file could not be parsed; and whether the folder itself could not be read.
    private func liveSessionFiles() -> (files: [(file: SessionFile, stat: FileStat)], unrecognized: Int, failed: Bool) {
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
        if case .failed = listing { return (live, unrecognized.count, true) }
        return (live.sorted { $0.file.pid < $1.file.pid }, unrecognized.count, false)
    }

    /// One file standing for the group: the most active member (busy > waiting > idle > unknown,
    /// then the newest status) gives status, waitingFor, pid, entrypoint, name and `since`; the
    /// process start is the group's earliest, so a child written since any member started is kept.
    static func merge(_ members: [(file: SessionFile, stat: FileStat)]) -> (file: SessionFile, stat: FileStat) {
        func rank(_ status: SessionStatus) -> Int {
            switch status {
            case .busy: 3
            case .waiting: 2
            case .idle: 1
            case .unknown: 0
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

    // MARK: Transcript and title

    private func locateTranscript(_ file: SessionFile, state: inout ScanState) -> String? {
        let fileName = "\(file.sessionID).jsonl"
        let cacheKey = "session:\(file.sessionID)"
        state.seen.insert(cacheKey)
        if let cached = state.transcriptPaths[file.sessionID], FileProbe.info(cached)?.isRegularFile == true {
            return cached
        }
        let preferred = Self.join(projectsPath, AgentWakePaths.projectFolderName(forCwd: file.cwd), fileName)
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

    private func latestTitle(path: String, state: inout ScanState) -> String? {
        guard let info = FileProbe.info(path), info.isRegularFile else { return nil }
        state.seen.insert(path)
        var entry = state.titles[path] ?? TitleCacheEntry(inode: info.inode, consumed: 0, title: nil)
        if entry.inode != info.inode || info.size < entry.consumed {
            entry = TitleCacheEntry(inode: info.inode, consumed: 0, title: nil)
        }
        if info.size > entry.consumed {
            state.statistics.opened.insert(path)
            var latest = entry.title
            let outcome = LineReader.read(
                path: path, from: entry.consumed, to: info.size,
                maxLineBytes: TranscriptLine.aiTitleMaxLineBytes
            ) { line in
                if let title = TranscriptLine.aiTitle(line) { latest = title }
                return true
            }
            if let outcome {
                entry.consumed = outcome.consumed
                entry.title = latest
                state.statistics.bytesRead += outcome.bytesRead
            }
        }
        state.titles[path] = entry
        return entry.title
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
                  !meta.finished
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
            // The summary is written when the run ends; whatever it left unfinished is not running.
            if FileProbe.info(Self.join(summariesDirectory, "\(run).json")) != nil { continue }
            let runDirectory = Self.join(runsDirectory, run)
            let journalPath = Self.join(runDirectory, "journal.jsonl")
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

    /// Shell-snapshot processes per session pid. Pipelines fork copies of the tool shell with the
    /// same command line, so a match below another match is part of it and is not counted.
    static func count(_ table: [ProcessEntry], sessionPIDs: Set<Int32>, markers: [String] = [marker]) -> [Int32: Int] {
        guard !sessionPIDs.isEmpty else { return [:] }
        var parent: [Int32: Int32] = [:]
        var shells = Set<Int32>()
        for process in table {
            parent[process.pid] = process.parentPID
            if markers.contains(where: process.commandLine.contains) { shells.insert(process.pid) }
        }
        var counts: [Int32: Int] = [:]
        for shell in shells {
            var current = parent[shell]
            var steps = 0
            while let pid = current, pid > 1, steps < 64 {
                if sessionPIDs.contains(pid) {
                    counts[pid, default: 0] += 1
                    break
                }
                if shells.contains(pid) { break }
                current = parent[pid]
                steps += 1
            }
        }
        return counts
    }
}

// MARK: Caches

struct ScanStatistics: Equatable, Sendable {
    var bytesRead = 0
    /// Every file the scan opened (session files excluded).
    var opened: Set<String> = []
}

struct TitleCacheEntry: Equatable, Sendable {
    var inode: UInt64
    var consumed: Int64
    var title: String?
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

    mutating func apply(_ event: JournalEvent) {
        switch event.kind {
        case .started:
            guard let id = event.agentID else { return }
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
        case .other:
            break
        }
    }

    func isFinished(_ agent: StartedAgent) -> Bool {
        finishedIDs.contains(agent.id) || agent.key.map(finishedKeys.contains) == true
    }
}

struct ScanState: Sendable {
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
    }

    /// Forgets whatever the pass did not touch, so ended sessions and finished runs free their entries.
    mutating func endPass() {
        titles = titles.filter { seen.contains($0.key) }
        metas = metas.filter { seen.contains($0.key) }
        journals = journals.filter { seen.contains($0.key) }
        firstTimestamps = firstTimestamps.filter { seen.contains($0.key) }
        transcriptPaths = transcriptPaths.filter { seen.contains("session:\($0.key)") }
    }
}
