import LastTrackCore
@testable import LastTrackScan
import Foundation
import Testing

/// Scans the real `~/.claude` of this Mac with the production process inspector and prints the
/// structure it found (names, labels, start times, counts; never transcript contents) plus the
/// cost of one scan. Opt-in: `LASTTRACK_LIVE_SCAN=1 swift test --filter LiveScan`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LASTTRACK_LIVE_SCAN"] == "1"))
func liveScanOfThisMac() {
    let inspector = SystemProcessInspector()
    let scanner = SessionScanner(paths: .current, processes: inspector)
    let iso = Date.ISO8601FormatStyle()

    let clock = ContinuousClock()
    var snapshot = Snapshot.empty(at: Date())
    let cold = clock.measure { snapshot = scanner.scan() }
    let coldBytes = scanner.lastStatistics.bytesRead
    var warm: [Duration] = []
    for _ in 0..<20 { warm.append(clock.measure { snapshot = scanner.scan() }) }
    let warmBytes = scanner.lastStatistics.bytesRead
    let roots = Set(snapshot.sessions.map(\.pid))
    let processes = clock.measure { _ = inspector.listProcesses(argumentsUnder: roots) }

    print("live: cold scan \(cold), read \(coldBytes) bytes")
    print("live: warm scan median \(warm.sorted()[warm.count / 2]), max \(warm.max()!), last read \(warmBytes) bytes")
    print("live: listProcesses alone \(processes)")
    for session in snapshot.sessions {
        print("live: session pid=\(session.pid) id=\(session.id) status=\(session.status.rawValue) " +
              "name=\"\(session.name)\" since=\(session.since.formatted(iso)) shells=\(session.backgroundShellCount) " +
              "children=\(session.children.count) working=\(session.isWorking)")
        for child in session.children {
            print("live:   \(child.kind.rawValue) \(child.id) \"\(child.name)\" phase=\(child.phase ?? "-") " +
                  "since=\(child.since.formatted(iso))")
        }
    }
    print("live: agentCount=\(snapshot.agentCount) working=\(snapshot.summary.workingCount) waiting=\(snapshot.summary.waiting.count)")
    #expect(!snapshot.sessions.isEmpty)
}

/// Reads every plain rollout file in this Mac's Codex folder with the Codex line reader and prints
/// counts only (files, lines by verdict, open turns, sessions with an id and a folder), never a
/// value from a file. Opt-in: `LASTTRACK_LIVE_SCAN=1 swift test --filter liveCodex`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LASTTRACK_LIVE_SCAN"] == "1"))
func liveCodexRolloutsOfThisMac() {
    let sessions = SessionScanner.directoryPath(LastTrackPaths.current.codexSessions)
    var files: [String] = []
    if let walker = FileManager.default.enumerator(atPath: sessions) {
        while let relative = walker.nextObject() as? String {
            let name = (relative as NSString).lastPathComponent
            if name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") { files.append(sessions + "/" + relative) }
        }
    }
    var states: [CodexRolloutState] = []
    var bytes = 0
    let clock = ContinuousClock()
    let elapsed = clock.measure {
        for path in files {
            guard let info = FileProbe.info(path) else { continue }
            var state = CodexRolloutState(inode: info.inode)
            let outcome = LineReader.read(path: path, from: 0, to: info.size, maxLineBytes: CodexLine.maxLineBytes) { line in
                state.apply(CodexLine.parse(line), fallback: info.modified)
                return true
            }
            bytes += outcome?.bytesRead ?? 0
            states.append(state)
        }
    }
    print("live codex: \(files.count) plain rollout files, \(bytes) bytes read cold in \(elapsed)")
    print("live codex: lines recognized \(states.map(\.recognizedLines).reduce(0, +)), unrecognized \(states.map(\.unrecognizedLines).reduce(0, +))")
    print("live codex: unknown-format files \(states.filter(\.isUnknownFormat).count), open turn at end \(states.filter(\.hasOpenTurn).count), subagent threads \(states.filter(\.isSubagent).count)")
    print("live codex: with session id \(states.filter { $0.sessionID != nil }.count), with folder \(states.filter { $0.cwd != nil }.count), with an ended turn \(states.filter { $0.lastEndedAt != nil }.count)")
    #expect(states.allSatisfy { !$0.isUnknownFormat })
}

/// The whole tick's scan (default folder, extra folders, Codex, process-only agents) on this Mac,
/// cold and warm, against the Claude Code scan alone. Prints counts and timings only.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LASTTRACK_LIVE_SCAN"] == "1"))
func liveComposedScanCostOfThisMac() {
    let inspector = SystemProcessInspector()
    let alone = SessionScanner(paths: .current, processes: inspector)
    let composed = AgentScan(paths: .current, processes: inspector)
    let settings = ScanSettings()
    let clock = ContinuousClock()
    _ = alone.scan()
    var snapshot = Snapshot.empty(at: Date())
    let cold = clock.measure { snapshot = composed.scan(settings) }
    var aloneTimes: [Duration] = []
    var composedTimes: [Duration] = []
    for _ in 0..<30 {
        aloneTimes.append(clock.measure { _ = alone.scan() })
        composedTimes.append(clock.measure { snapshot = composed.scan(settings) })
    }
    let median = { (values: [Duration]) in values.sorted()[values.count / 2] }
    print("live composed: cold \(cold); warm median \(median(composedTimes)), max \(composedTimes.max()!)")
    print("live composed: Claude Code scan alone, warm median \(median(aloneTimes)), max \(aloneTimes.max()!)")
    let byKind = Dictionary(grouping: snapshot.sessions, by: \.kind).mapValues(\.count)
    let bySource = Dictionary(grouping: snapshot.sessions, by: \.source).mapValues(\.count)
    print("live composed: sessions by tool \(byKind.map { "\($0.key.rawValue)=\($0.value)" }.sorted()), by source \(bySource.map { "\($0.key.rawValue)=\($0.value)" }.sorted())")
    print("live composed: working \(snapshot.summary.workingCount), uncertain \(snapshot.uncertainCount), roots \(snapshot.claudeRoots.count), blind \(snapshot.scanFailed)")
    #expect(!snapshot.claudeRoots.isEmpty)
}
