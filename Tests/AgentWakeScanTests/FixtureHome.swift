import AgentWakeCore
import Darwin
import Foundation
import Synchronization

/// A temporary home holding a copy of a fixture `~/.claude` tree, with file times set relative
/// to a fixed `now` (git does not keep modification times).
struct FixtureHome {
    /// 2026-12-06T03:00:00Z, the instant every fixture timestamp is written against.
    static let now = Date(timeIntervalSince1970: 1_796_526_000)
    static let defaultAge: TimeInterval = 10

    let root: URL
    let claude: URL

    var paths: AgentWakePaths { AgentWakePaths(home: root, claudeDirectory: claude) }

    static var fixturesFolder: URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: ".fixtures", directoryHint: .isDirectory)
    }

    /// Ages (seconds before `now`) of the busy-night files that are not fresh.
    static let busyNightAges: [String: TimeInterval] = {
        let alpha = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101/subagents/"
        let beta = "projects/-Users-test-elsewhere/bbbb2222-0000-4000-8000-000000000202/subagents/"
        return [
            alpha + "agent-a0000000000000004.jsonl": 45 * 60,
            alpha + "agent-a0000000000000006.jsonl": 3 * 3600,
            alpha + "agent-a0000000000000006.meta.json": 3 * 3600,
            alpha + "workflows/wf_run1/agent-a1000000000000002.jsonl": 40 * 60,
            alpha + "workflows/wf_run1/agent-a1000000000000004.meta.json": 20,
            alpha + "workflows/wf_old/journal.jsonl": 3 * 3600,
            alpha + "workflows/wf_old/agent-a3000000000000001.jsonl": 3 * 3600,
            alpha + "workflows/wf_old/agent-a3000000000000001.meta.json": 3 * 3600,
            beta + "agent-b0000000000000001.jsonl": 60,
            beta + "agent-b0000000000000002.jsonl": 40 * 60,
            beta + "agent-b0000000000000002.meta.json": 40 * 60,
            beta + "workflows/wf_idle/agent-b1000000000000001.jsonl": 5 * 60,
            beta + "workflows/wf_idle/agent-b1000000000000002.jsonl": 50 * 60,
        ]
    }()

    /// Copy of `.fixtures/busy-night`, plus the files git cannot hold: a FIFO standing in for a
    /// session `.key` file and a FIFO named like a session file. Opening either would block.
    static func busyNight() throws -> FixtureHome {
        let home = try empty(copying: "busy-night")
        let enumerator = FileManager.default.enumerator(atPath: home.claude.path(percentEncoded: false))
        while let relative = enumerator?.nextObject() as? String {
            guard enumerator?.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
            try home.setAge(relative, busyNightAges[relative] ?? defaultAge)
        }
        try home.makeFIFO("sessions/101.0123456789abcdef.key")
        try home.makeFIFO("sessions/999.json")
        return home
    }

    static func empty(copying fixture: String? = nil) throws -> FixtureHome {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "agentwake-scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        let claude = root.appending(path: ".claude", directoryHint: .isDirectory)
        if let fixture {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: fixturesFolder.appending(path: fixture), to: claude)
        } else {
            try FileManager.default.createDirectory(
                at: claude.appending(path: "sessions"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: claude.appending(path: "projects"), withIntermediateDirectories: true)
        }
        return FixtureHome(root: root, claude: claude)
    }

    func url(_ relative: String) -> URL { claude.appending(path: relative) }
    func path(_ relative: String) -> String { url(relative).path(percentEncoded: false) }

    func write(_ relative: String, _ text: String, age: TimeInterval = defaultAge) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
        try setAge(relative, age)
    }

    func append(_ relative: String, _ text: String, age: TimeInterval = defaultAge) throws {
        let handle = try FileHandle(forWritingTo: url(relative))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
        try setAge(relative, age)
    }

    /// Sets the modification time to `now - age`. APFS pulls the birth time back with it when the
    /// new time is earlier, which is what the creation-time fallbacks are tested against.
    func setAge(_ relative: String, _ age: TimeInterval) throws {
        let seconds = FixtureHome.now.timeIntervalSince1970 - age
        var times = [timeval](repeating: timeval(tv_sec: Int(seconds), tv_usec: 0), count: 2)
        guard utimes(path(relative), &times) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path(relative)])
        }
    }

    func makeFIFO(_ relative: String) throws {
        guard mkfifo(path(relative), 0o600) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path(relative)])
        }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// Fixture process table: which pids are live Claude sessions, plus Bash tool shells.
enum FixtureProcesses {
    static let busyNight = FakeProcessInspector(
        alive: [101, 202, 303, 505, 808, 909],
        claude: [101, 202, 303, 808, 909],
        processes: [
            ProcessEntry(pid: 101, parentPID: 1, commandLine: "claude"),
            ProcessEntry(pid: 5001, parentPID: 101, commandLine:
                "/bin/zsh -c source /Users/test/.claude/shell-snapshots/snapshot-zsh-1-abc.sh 2>/dev/null || true && eval 'swift build'"),
            ProcessEntry(pid: 700, parentPID: 1, commandLine: "-zsh"),
            ProcessEntry(pid: 808, parentPID: 700, commandLine: "claude"),
            ProcessEntry(pid: 9001, parentPID: 808, commandLine:
                "/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-2-def.sh && eval 'sleep 600 | cat'"),
            ProcessEntry(pid: 9002, parentPID: 9001, commandLine: "sleep 600"),
            // zsh forks a copy of itself for the pipeline: same command line, one shell.
            ProcessEntry(pid: 9003, parentPID: 9001, commandLine:
                "/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-2-def.sh && eval 'sleep 600 | cat'"),
            ProcessEntry(pid: 9004, parentPID: 9003, commandLine: "cat"),
            ProcessEntry(pid: 9100, parentPID: 1, commandLine:
                "/bin/zsh -c source /Users/test/.claude/shell-snapshots/snapshot-zsh-3.sh"),
            ProcessEntry(pid: 9200, parentPID: 9201, commandLine:
                "/bin/zsh -c source /Users/test/.claude/shell-snapshots/snapshot-zsh-4.sh"),
            ProcessEntry(pid: 9300, parentPID: 9301, commandLine:
                "/bin/zsh -c source /Users/test/.claude/shell-snapshots/snapshot-zsh-5.sh"),
            ProcessEntry(pid: 9301, parentPID: 9300, commandLine: "loop"),
        ]
    )
}

/// A process table the test can change between scans.
final class SwitchableProcesses: ProcessInspecting {
    private let current: Mutex<FakeProcessInspector>

    init(_ initial: FakeProcessInspector) { current = Mutex(initial) }

    func set(_ inspector: FakeProcessInspector) { current.withLock { $0 = inspector } }

    func isAlive(pid: Int32) -> Bool { current.withLock { $0.isAlive(pid: pid) } }
    func isClaude(pid: Int32, procStart: String?) -> Bool {
        current.withLock { $0.isClaude(pid: pid, procStart: procStart) }
    }
    func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        current.withLock { $0.listProcesses(argumentsUnder: roots) }
    }
    func isStopped(pid: Int32) -> Bool { current.withLock { $0.isStopped(pid: pid) } }
    func cpuTime(pid: Int32) -> TimeInterval? { current.withLock { $0.cpuTime(pid: pid) } }
}

extension Snapshot {
    func session(pid: Int32) -> AgentSession? { sessions.first { $0.pid == pid } }
}

extension Date {
    static func iso(_ text: String) -> Date {
        try! Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(text)
    }
}
