import LastTrackCore
@testable import LastTrackScan
import Foundation

/// A process table the test can change between passes, forwarding every member (the four
/// on-demand queries included) and counting the argv and environment reads.
final class ProviderProcesses: ProcessInspecting {
    private let current: Locked<FakeProcessInspector>
    private let reads = Locked<(arguments: [Int32], environment: [Int32])>(([], []))

    init(_ initial: FakeProcessInspector) { current = Locked(initial) }

    func set(_ inspector: FakeProcessInspector) { current.withLock { $0 = inspector } }
    func update(_ change: (inout FakeProcessInspector) -> Void) { current.withLock { change(&$0) } }

    var argumentReads: [Int32] { reads.withLock { $0.arguments } }
    var environmentReads: [Int32] { reads.withLock { $0.environment } }

    func isAlive(pid: Int32) -> Bool { current.withLock { $0.isAlive(pid: pid) } }
    func isClaude(pid: Int32, procStart: String?) -> Bool { current.withLock { $0.isClaude(pid: pid, procStart: procStart) } }
    func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        current.withLock { $0.listProcesses(argumentsUnder: roots) }
    }
    func isStopped(pid: Int32) -> Bool { current.withLock { $0.isStopped(pid: pid) } }
    func cpuTime(pid: Int32) -> TimeInterval? { current.withLock { $0.cpuTime(pid: pid) } }
    func arguments(pid: Int32) -> [String]? {
        reads.withLock { $0.arguments.append(pid) }
        return current.withLock { $0.arguments(pid: pid) }
    }
    func environmentValue(_ name: String, pid: Int32) -> String? {
        reads.withLock { $0.environment.append(pid) }
        return current.withLock { $0.environmentValue(name, pid: pid) }
    }
    func startTime(pid: Int32) -> Date? { current.withLock { $0.startTime(pid: pid) } }
    func workingDirectory(pid: Int32) -> String? { current.withLock { $0.workingDirectory(pid: pid) } }
    func openFiles(pid: Int32) -> [String]? { current.withLock { $0.openFiles(pid: pid) } }
}

/// A temporary home with a Codex folder beside the Claude one.
struct CodexHome {
    let home: FixtureHome

    var codex: URL { home.root.appending(path: ".codex", directoryHint: .isDirectory) }
    var paths: LastTrackPaths { LastTrackPaths(home: home.root, claudeDirectory: home.claude, codexDirectory: codex) }

    static func make() throws -> CodexHome {
        let home = try FixtureHome.empty()
        let made = CodexHome(home: home)
        try FileManager.default.createDirectory(at: made.codex.appending(path: "sessions"), withIntermediateDirectories: true)
        return made
    }

    static let day = "sessions/2026/12/06/"

    func url(_ relative: String) -> URL { codex.appending(path: relative) }
    func path(_ relative: String) -> String { url(relative).path(percentEncoded: false) }

    /// Writes `lines` (each ended by a newline unless `partialTail` is given, which is appended
    /// as is), modified `age` seconds before `FixtureHome.now`.
    func write(_ relative: String, _ lines: [String], partialTail: String = "", age: TimeInterval = 10) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = lines.map { $0 + "\n" }.joined() + partialTail
        try Data(text.utf8).write(to: target)
        try setAge(relative, age)
    }

    func append(_ relative: String, _ text: String, age: TimeInterval = 10) throws {
        let handle = try FileHandle(forWritingTo: url(relative))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
        try setAge(relative, age)
    }

    func setAge(_ relative: String, _ age: TimeInterval) throws {
        let seconds = FixtureHome.now.timeIntervalSince1970 - age
        var times = [timeval](repeating: timeval(tv_sec: Int(seconds), tv_usec: 0), count: 2)
        guard utimes(path(relative), &times) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    func remove() { home.remove() }
}

/// Hand-made rollout lines: routing fields only, no conversation.
enum Rollout {
    static func fileName(_ id: String) -> String { "rollout-2026-12-06T01-00-00-\(id).jsonl" }

    static func meta(id: String, cwd: String, source: String = #""cli""#) -> String {
        #"{"timestamp":"2026-12-06T01:00:00.000Z","type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(cwd)","source":\#(source),"originator":"test","cli_version":"0.0.0"}}"#
    }

    static func started(_ turn: String, at time: String = "2026-12-06T02:50:00.000Z") -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"task_started","turn_id":"\#(turn)","started_at":1796525400}}"#
    }

    static func complete(_ turn: String, at time: String = "2026-12-06T02:55:00.000Z") -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"task_complete","turn_id":"\#(turn)","last_agent_message":"x"}}"#
    }

    static func aborted(_ turn: String, at time: String = "2026-12-06T02:56:00.000Z") -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"turn_aborted","turn_id":"\#(turn)","reason":"interrupted"}}"#
    }

    static let item = #"{"timestamp":"2026-12-06T02:51:00.000Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[]}}"#
    static let tokens = #"{"timestamp":"2026-12-06T02:52:00.000Z","type":"event_msg","payload":{"type":"token_count"}}"#
}
