import LastTrackCore
@testable import LastTrackScan
import Foundation
import Testing

/// F3b: a session that says busy while its process tree uses no CPU and its transcript does not
/// grow for `busyBackstopAfter` becomes stalled, which is the existing uncertain state.
@Suite struct BusyBackstopTests {
    static let sessionID = "5ta11ed0-0000-4000-8000-000000000001"
    static let transcript = "projects/-w-stuck/\(sessionID).jsonl"
    static let table = [
        ProcessEntry(pid: 60, parentPID: 1, commandLine: "claude"),
        ProcessEntry(pid: 61, parentPID: 60, commandLine: "node"),
    ]

    let home: FixtureHome
    let clock = ManualWallClock(FixtureHome.now)
    let processes = SwitchableProcesses(FakeProcessInspector(alive: [60], processes: table, cpu: [60: 100, 61: 5]))

    init() throws {
        home = try FixtureHome.empty()
        try writeSession(status: "busy", since: 1_796_520_000_000)
        try home.write(Self.transcript, #"{"type":"user","timestamp":"2026-12-06T02:00:00Z"}"# + "\n")
    }

    func writeSession(status: String, since: Int) throws {
        try home.write(
            "sessions/60.json",
            #"{"pid":60,"sessionId":"\#(Self.sessionID)","cwd":"/w/stuck","status":"\#(status)","statusUpdatedAt":\#(since)}"#)
    }

    func scanner(backstop: TimeInterval = 1800) -> SessionScanner {
        SessionScanner(paths: home.paths, processes: processes, clock: clock, busyBackstopAfter: backstop)
    }

    func session(_ snapshot: Snapshot) throws -> AgentSession { try #require(snapshot.session(pid: 60)) }

    func setCPU(_ cpu: [Int32: TimeInterval]) {
        processes.set(FakeProcessInspector(alive: [60], processes: Self.table, cpu: cpu))
    }

    @Test func aQuietBusySessionBecomesUncertainAfterTheBackstop() throws {
        defer { home.remove() }
        let scanner = scanner()
        #expect(try !session(scanner.scan()).stalled, "counted from the first sight, never stalled at once")
        clock.advance(by: 29 * 60)
        #expect(try !session(scanner.scan()).stalled)
        clock.advance(by: 60)
        let snapshot = scanner.scan()
        let stalled = try session(snapshot)
        #expect(stalled.stalled)
        #expect(stalled.status == .busy, "the file's word is kept")
        #expect(!stalled.isBusy && !stalled.isWorking && stalled.isUncertain && !stalled.countsForHolds)
        let summary = snapshot.summary
        #expect(summary.workingCount == 0 && summary.uncertainCount == 1)
        #expect(!WorkRule.isHoldWorkPresent(summary, now: clock.now(), waitingPatience: 600))
        #expect(WorkRule.blocksShutdown(summary, now: clock.now(), waitingPatience: 600))
    }

    @Test func cpuInTheProcessTreeKeepsItBusy() throws {
        defer { home.remove() }
        let scanner = scanner()
        _ = scanner.scan()
        clock.advance(by: 20 * 60)
        setCPU([60: 100, 61: 8])  // a helper under the session used 3 s
        #expect(try !session(scanner.scan()).stalled)
        clock.advance(by: 20 * 60)
        #expect(try !session(scanner.scan()).stalled, "30 min not yet reached since the CPU moved")
        clock.advance(by: 11 * 60)
        #expect(try session(scanner.scan()).stalled)
        setCPU([60: 104, 61: 12])
        #expect(try !session(scanner.scan()).stalled, "work again: busy again at once")
    }

    @Test func theSessionProcessRedrawingItsTerminalDoesNotKeepItBusy() throws {
        defer { home.remove() }
        let scanner = scanner()
        _ = scanner.scan()
        // A hung request: the claude process animates its spinner (about 2 s a minute, measured
        // on a real busy session), nothing below it moves and the transcript does not grow.
        var cpu: TimeInterval = 100
        for _ in 0..<31 {
            clock.advance(by: 60)
            cpu += 2
            setCPU([60: cpu, 61: 5])
            _ = scanner.scan()
        }
        #expect(try session(scanner.scan()).stalled)
    }

    @Test func aSessionWithoutChildProcessesCanStall() throws {
        defer { home.remove() }
        let alone = [ProcessEntry(pid: 60, parentPID: 1, commandLine: "claude")]
        processes.set(FakeProcessInspector(alive: [60], processes: alone, cpu: [60: 100]))
        let scanner = scanner()
        _ = scanner.scan()
        clock.advance(by: 31 * 60)
        #expect(try session(scanner.scan()).stalled)
    }

    @Test func aGrowingTranscriptKeepsItBusy() throws {
        defer { home.remove() }
        let scanner = scanner()
        _ = scanner.scan()
        clock.advance(by: 25 * 60)
        try home.append(Self.transcript, #"{"type":"assistant","timestamp":"2026-12-06T02:30:00Z"}"# + "\n")
        #expect(try !session(scanner.scan()).stalled)
        clock.advance(by: 25 * 60)
        #expect(try !session(scanner.scan()).stalled)
        clock.advance(by: 6 * 60)
        #expect(try session(scanner.scan()).stalled)
    }

    @Test func aNewBusyStretchStartsTheCountAgain() throws {
        defer { home.remove() }
        let scanner = scanner()
        _ = scanner.scan()
        clock.advance(by: 31 * 60)
        #expect(try session(scanner.scan()).stalled)
        try writeSession(status: "idle", since: 1_796_527_000_000)
        #expect(try !session(scanner.scan()).stalled, "only busy can be stalled")
        try writeSession(status: "busy", since: 1_796_527_900_000)
        #expect(try !session(scanner.scan()).stalled)
        clock.advance(by: 29 * 60)
        #expect(try !session(scanner.scan()).stalled)
    }

    @Test func aCPUThatCannotBeReadNeverStalls() throws {
        defer { home.remove() }
        setCPU([:])
        let scanner = scanner()
        _ = scanner.scan()
        clock.advance(by: 3 * 3600)
        let session = try session(scanner.scan())
        #expect(!session.stalled && session.isBusy && session.countsForHolds)
    }

    @Test func aStalledSessionWithARunningChildStillWorks() throws {
        defer { home.remove() }
        let directory = "projects/-w-stuck/\(Self.sessionID)/subagents/"
        try home.write(directory + "agent-a5000000000000001.meta.json", #"{"agentType":"x","description":"child"}"#)
        try home.write(directory + "agent-a5000000000000001.jsonl", #"{"timestamp":"2026-12-06T02:00:00Z"}"# + "\n")
        let scanner = scanner(backstop: 60)
        _ = scanner.scan()
        clock.advance(by: 120)
        let session = try session(scanner.scan())
        #expect(session.stalled)
        #expect(session.isWorking && !session.isUncertain, "the child's own rules decide")
    }

    @Test func rowsCarryTheirFolderAndTheSnapshotNamesIt() throws {
        defer { home.remove() }
        let snapshot = scanner().scan()
        let session = try session(snapshot)
        #expect(session.kind == .claudeCode && session.source == .sessionFile)
        #expect(session.profile == ".claude")
        #expect(snapshot.claudeRoots == [home.claude.path(percentEncoded: false).trimmingSuffix("/")])
        #expect(!snapshot.showsProfiles, "one folder: no profile shown")
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        var text = self
        while text.count > 1, text.hasSuffix(suffix) { text.removeLast(suffix.count) }
        return text
    }
}
