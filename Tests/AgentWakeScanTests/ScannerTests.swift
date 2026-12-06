import AgentWakeCore
@testable import AgentWakeScan
import Foundation
import Synchronization
import Testing

@Test func emptyClaudeFolderGivesEmptySnapshot() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "agentwake-scan-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home.appending(path: ".claude/sessions"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date(timeIntervalSince1970: 1_796_524_340)
    let scanner = SessionScanner(paths: AgentWakePaths(home: home), processes: FakeProcessInspector(), clock: ManualWallClock(now))

    let snapshot = scanner.scan()

    #expect(snapshot.sessions.isEmpty)
    #expect(snapshot.takenAt == now)
}

@Test func missingClaudeFolderGivesEmptySnapshot() {
    let home = FileManager.default.temporaryDirectory.appending(path: "agentwake-missing-\(UUID().uuidString)")
    let scanner = SessionScanner(
        paths: AgentWakePaths(home: home), processes: FakeProcessInspector(alive: [1]), clock: ManualWallClock(FixtureHome.now))

    #expect(scanner.scan().sessions.isEmpty)
}

/// The busy-night fixture, scanned once. See `.fixtures/busy-night` and `FixtureHome.busyNightAges`.
@Suite struct BusyNightFixture {
    let snapshot: Snapshot

    init() throws {
        let home = try FixtureHome.busyNight()
        defer { home.remove() }
        let scanner = SessionScanner(
            paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
        snapshot = scanner.scan()
    }

    @Test func keepsOnlyLiveClaudeSessions() {
        // 404: dead pid (crash leftover). 505: pid alive but not Claude (reused). 606: malformed.
        // 707: no sessionId. 999.json: a FIFO, never opened.
        #expect(snapshot.sessions.map(\.pid).sorted() == [101, 202, 303, 808, 909])
        #expect(snapshot.takenAt == FixtureHome.now)
    }

    @Test func busySessionFieldsComeFromTheSessionFile() throws {
        let alpha = try #require(snapshot.session(pid: 101))
        #expect(alpha.id == "aaaa1111-0000-4000-8000-000000000101")
        #expect(alpha.status == .busy)
        #expect(alpha.since == FixtureHome.now.addingTimeInterval(-900))
        #expect(alpha.cwd == "/Users/test/Code/alpha")
        #expect(alpha.entrypoint == "cli")
        #expect(alpha.waitingFor == nil)
    }

    @Test func nameIsTheLatestAiTitleWithWhitespaceCollapsed() throws {
        #expect(try #require(snapshot.session(pid: 101)).name == "Refonte du scanner")
        #expect(try #require(snapshot.session(pid: 808)).name == "Tâche de fond")
    }

    @Test func nameFallsBackToNameFieldThenCwd() throws {
        // 202's transcript has no ai-title and lives in another project folder than its cwd.
        #expect(try #require(snapshot.session(pid: 202)).name == "beta-3")
        #expect(try #require(snapshot.session(pid: 303)).name == "gamma")
    }

    @Test func runningAgentToolSubagents() throws {
        let alpha = try #require(snapshot.session(pid: 101))
        let agents = alpha.children.filter { $0.kind == .agent }
        // 01: no finished key. 03: finished false. 04: silent 45 min but the parent is busy.
        // Not 02 (finished), 05 (malformed meta), 06 (written before the session process started).
        #expect(agents.map(\.id) == ["a0000000000000004", "a0000000000000001", "a0000000000000003"])
        #expect(agents.map(\.name) == ["long build", "probe child", "Fetch docs"])
        #expect(agents.map(\.since) == [
            .iso("2026-12-06T02:10:00Z"), .iso("2026-12-06T02:50:00Z"), .iso("2026-12-06T02:55:00Z"),
        ])
        #expect(agents.allSatisfy { $0.phase == nil })
    }

    @Test func runningWorkflowAgents() throws {
        let alpha = try #require(snapshot.session(pid: 101))
        let workflow = alpha.children.filter { $0.kind == .workflow }
        // wf_run1: 01 has a result, 03 has a result matched by key only; 02 is silent 40 min under a
        // busy parent; 04 has no transcript yet; 05 has no label in the journal.
        // wf_done has a summary: its started-without-result agent was cancelled. wf_old predates the process.
        #expect(workflow.map(\.id) == ["a1000000000000002", "a1000000000000005", "a1000000000000004"])
        #expect(workflow.map(\.name) == ["build:policy", "build:control", "build:power"])
        #expect(workflow.allSatisfy { $0.phase == "Build" })
        #expect(workflow.map(\.since) == [
            .iso("2026-12-06T02:31:00Z"), .iso("2026-12-06T02:33:00Z"),
            // No transcript: creation time of the meta file.
            FixtureHome.now.addingTimeInterval(-20),
        ])
    }

    @Test func childrenAreSortedByStart() throws {
        let alpha = try #require(snapshot.session(pid: 101))
        #expect(alpha.children.map(\.since) == alpha.children.map(\.since).sorted())
        #expect(alpha.children.count == 6)
    }

    @Test func idleSessionWorksThroughFreshChildrenAndDropsStaleOnes() throws {
        let beta = try #require(snapshot.session(pid: 202))
        #expect(beta.status == .idle)
        #expect(beta.isWorking)
        // b0..02 and b1..02 have been silent 40 and 50 min under an idle parent.
        #expect(beta.children.map(\.id) == ["b1000000000000001", "b0000000000000001"])
        #expect(beta.children.map(\.name) == ["verify:fresh", "idle child"])
        #expect(beta.children.map(\.phase) == ["Verify", nil])
        // Idle: the stretch of work starts with the oldest running child.
        #expect(beta.since == .iso("2026-12-06T02:40:00Z"))
    }

    @Test func waitingSession() throws {
        let gamma = try #require(snapshot.session(pid: 303))
        #expect(gamma.status == .waiting)
        #expect(gamma.waitingFor == "input needed")
        #expect(gamma.since == FixtureHome.now.addingTimeInterval(-180))
        #expect(gamma.isWaiting)
        #expect(snapshot.summary.waiting == [WaitingSession(sessionID: gamma.id, since: gamma.since)])
    }

    @Test func idleSessionWithBackgroundShellIsWorking() throws {
        let delta = try #require(snapshot.session(pid: 808))
        #expect(delta.status == .idle)
        #expect(delta.children.isEmpty)
        // 9001 counts once: 9003 is its pipeline fork; 9100, 9200 and 9300 never reach a session.
        #expect(delta.backgroundShellCount == 1)
        #expect(delta.isWorking)
        #expect(delta.since == FixtureHome.now.addingTimeInterval(-1200))
        #expect(try #require(snapshot.session(pid: 101)).backgroundShellCount == 1)
    }

    @Test func unknownStatusIsTolerated() throws {
        let epsilon = try #require(snapshot.session(pid: 909))
        #expect(epsilon.status == .unknown)
        #expect(epsilon.name == "epsilon")
        #expect(!epsilon.isWorking)
    }

    @Test func summaryCounts() {
        #expect(Set(snapshot.workingSessions.map(\.pid)) == [101, 202, 808])
        #expect(snapshot.summary.workingCount == 3)
        #expect(snapshot.agentCount == 3 + 6 + 2)
    }
}

@Test func deadSessionDisappearsAndItsChildrenWithIt() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let processes = SwitchableProcesses(FixtureProcesses.busyNight)
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: ManualWallClock(FixtureHome.now))
    #expect(scanner.scan().session(pid: 101) != nil)

    var table = FixtureProcesses.busyNight
    table.alive.remove(101)
    processes.set(table)

    let snapshot = scanner.scan()
    #expect(snapshot.session(pid: 101) == nil)
    #expect(!snapshot.sessions.flatMap(\.children).contains { $0.id.hasPrefix("a") })
}

@Test func completedRunSummaryEndsItsAgents() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let alpha = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101"
    #expect(try #require(scanner.scan().session(pid: 101)).children.count == 6)

    try home.write("\(alpha)/workflows/wf_run1.json", #"{"runId":"wf_run1","status":"completed"}"#)

    let children = try #require(scanner.scan().session(pid: 101)).children
    #expect(children.allSatisfy { $0.kind == .agent })
    #expect(children.count == 3)
}

@Test func aResumedRunWhoseJournalMovedOnAfterItsSummaryIsLiveAgain() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let alpha = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101"
    // The summary of the run's first completion is older than the journal, written again since.
    try home.write("\(alpha)/workflows/wf_run1.json", #"{"runId":"wf_run1","status":"completed"}"#, age: 3600)
    let children = try #require(scanner.scan().session(pid: 101)).children
    #expect(children.count == 6)

    // A summary at least as new as the journal still ends the run.
    try home.write("\(alpha)/workflows/wf_run1.json", #"{"runId":"wf_run1","status":"completed"}"#, age: 0)
    #expect(try #require(scanner.scan().session(pid: 101)).children.count == 3)
}

@Test func resultAppendedToJournalEndsThatAgent() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let journal = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101/subagents/workflows/wf_run1/journal.jsonl"
    _ = scanner.scan()

    try home.append(journal, #"{"type":"result","key":"v2:k2","agentId":"a1000000000000002","result":{"ok":true}}"# + "\n")

    let ids = try #require(scanner.scan().session(pid: 101)).children.map(\.id)
    #expect(!ids.contains("a1000000000000002"))
    #expect(ids.contains("a1000000000000005"))
}

@Test func staleRuleFollowsTheClockAndTheParentStatus() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let session = "11111111-0000-4000-8000-000000000001"
    let sessionFile = { (status: String) in
        #"{"pid":42,"sessionId":"\#(session)","cwd":"/w/p","status":"\#(status)","statusUpdatedAt":1796520000000,"startedAt":1796510000000}"#
    }
    try home.write("sessions/42.json", sessionFile("idle"))
    let subagents = "projects/-w-p/\(session)/subagents"
    try home.write("\(subagents)/agent-c0000000000000001.meta.json", #"{"description":"quiet"}"#)
    try home.write("\(subagents)/agent-c0000000000000001.jsonl",
                   #"{"type":"user","timestamp":"2026-12-06T02:00:00.000Z"}"# + "\n", age: 29 * 60)
    let clock = ManualWallClock(FixtureHome.now)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [42]), clock: clock)

    #expect(try #require(scanner.scan().session(pid: 42)).children.count == 1)

    clock.advance(by: 2 * 60)
    #expect(try #require(scanner.scan().session(pid: 42)).children.isEmpty)

    try home.write("sessions/42.json", sessionFile("busy"))
    #expect(try #require(scanner.scan().session(pid: 42)).children.count == 1)
}

@Test func customStaleAge() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now),
        staleAfter: 2 * 60)
    // Under the idle parent only the agent written 60 s ago survives a 2 min limit.
    #expect(try #require(scanner.scan().session(pid: 202)).children.map(\.id) == ["b0000000000000001"])
}

@Test func sessionFileFieldsAreParsedDefensively() {
    let full = Data(#"{"pid":7,"sessionId":"s","cwd":"/a/b","name":"n","status":"waiting","waitingFor":"dialog open","statusUpdatedAt":1796526000000,"startedAt":"1796500000000","entrypoint":"sdk-cli","extra":[1,{"x":null}]}"#.utf8)
    let file = SessionFile.parse(full, fallbackPID: nil)
    #expect(file?.pid == 7)
    #expect(file?.status == .waiting)
    #expect(file?.waitingFor == "dialog open")
    #expect(file?.statusUpdatedAt == FixtureHome.now)
    #expect(file?.startedAt == Date(timeIntervalSince1970: 1_796_500_000))
    #expect(file?.entrypoint == "sdk-cli")

    #expect(SessionFile.parse(Data(#"{"sessionId":"s"}"#.utf8), fallbackPID: 12)?.pid == 12)
    #expect(SessionFile.parse(Data(#"{"sessionId":"s","pid":"x"}"#.utf8), fallbackPID: nil) == nil)
    #expect(SessionFile.parse(Data(#"{"pid":7,"sessionId":""}"#.utf8), fallbackPID: nil) == nil)
    #expect(SessionFile.parse(Data(#"[1,2]"#.utf8), fallbackPID: 1) == nil)
    #expect(SessionFile.parse(Data(#"{"pid":true,"sessionId":"s"}"#.utf8), fallbackPID: nil) == nil)
    #expect(SessionFile.parse(Data(#"{"pid":7,"sessionId":"s","status":42}"#.utf8), fallbackPID: nil)?.status == .unknown)
}

@Test func garbageAnywhereNeverCrashes() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let session = "22222222-0000-4000-8000-000000000002"
    try home.write("sessions/43.json", #"{"pid":43,"sessionId":"\#(session)","cwd":"/w/q","status":"busy"}"#)
    let base = "projects/-w-q/\(session)"
    try home.write("projects/-w-q/\(session).jsonl", "\u{0}\u{1}garbage\n{\"type\":\"ai-title\",\"aiTitle\":42}\n{")
    try home.write("\(base)/subagents/agent-.meta.json", "{}")
    try home.write("\(base)/subagents/agent-x1.meta.json", "[]")
    try home.write("\(base)/subagents/agent-x2.meta.json", #"{"description":7,"finished":"maybe"}"#)
    try home.write("\(base)/subagents/agent-x2.jsonl", "\n\n{\"timestamp\":\"yesterday\"}\n")
    try home.write("\(base)/subagents/workflows/wf_x/journal.jsonl", "\u{FF}\u{FE}\n{\"type\":\"started\"}\n{\"type\":\"started\",\"agentId\":\"x3\"}\n")
    try home.write("\(base)/subagents/workflows/not-a-run/journal.jsonl", #"{"type":"started","agentId":"x4"}"#)
    try FileManager.default.createDirectory(at: home.url("\(base)/subagents/workflows/wf_empty"), withIntermediateDirectories: true)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [43]), clock: ManualWallClock(FixtureHome.now))

    let session43 = try #require(scanner.scan().session(pid: 43))

    #expect(session43.name == "q")
    // x2: unreadable fields ignored, timestamps unusable, so the jsonl creation time is used.
    // x3: started, no transcript, no meta: the journal's creation time.
    #expect(session43.children.map(\.id).sorted() == ["x2", "x3"])
    #expect(session43.children.first { $0.id == "x2" }?.name == "x2")
    #expect(session43.children.first { $0.id == "x2" }?.since == FixtureHome.now.addingTimeInterval(-FixtureHome.defaultAge))
}

@Test func filesSharingASessionIDMergeIntoOneBusyRow() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    // The older process is busy; a newer one on the same session is idle.
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"dup","cwd":"/w/a","status":"busy","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"dup","cwd":"/w/a","status":"idle","statusUpdatedAt":1796525000000}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [50, 51]), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    #expect(snapshot.sessions.count == 1)
    let session = try #require(snapshot.sessions.first)
    #expect(session.id == "dup")
    #expect(session.pid == 50)
    #expect(session.status == .busy)
    #expect(session.isWorking)
    #expect(snapshot.summary.workingCount == 1)
}

@Test func aShellUnderTheLosingProcessIsCounted() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"dup","cwd":"/w/a","status":"idle","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"dup","cwd":"/w/a","status":"waiting","statusUpdatedAt":1796525000000}"#)
    let processes = FakeProcessInspector(alive: [50, 51], processes: [
        ProcessEntry(pid: 50, parentPID: 1, commandLine: "claude"),
        ProcessEntry(pid: 51, parentPID: 1, commandLine: "claude"),
        ProcessEntry(pid: 6000, parentPID: 50, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'make'"),
    ])
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: ManualWallClock(FixtureHome.now))

    let session = try #require(scanner.scan().sessions.first)
    #expect(session.pid == 51, "waiting outranks idle")
    #expect(session.backgroundShellCount == 1)
    #expect(session.isWorking)
}

@Test(arguments: ["idle", "waiting"])
func anUnknownSiblingKeepsTheMergedSessionUncertain(_ siblingStatus: String) throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    // A newer build writes a status this app does not know: that process may be working.
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"dup","cwd":"/w/a","status":"\#(siblingStatus)","statusUpdatedAt":1796525000000}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"dup","cwd":"/w/a","status":"compacting","statusUpdatedAt":1796520000000}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [50, 51]), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    #expect(snapshot.sessions.count == 1)
    let session = try #require(snapshot.sessions.first)
    #expect(session.status == .unknown)
    #expect(session.pid == 51)
    #expect(snapshot.uncertainCount == 1)
    // A day later: past any waiting patience, so only the uncertainty holds the shutdown off.
    let later = FixtureHome.now.addingTimeInterval(86_400)
    #expect(!WorkRule.isWorkPresent(snapshot.summary, now: later, waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(snapshot.summary, now: later, waitingPatience: 600))
}

@Test func aBusySiblingOutranksAnUnknownOne() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"dup","cwd":"/w/a","status":"busy","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"dup","cwd":"/w/a","status":"compacting","statusUpdatedAt":1796525000000}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [50, 51]), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    let session = try #require(snapshot.sessions.first)
    #expect(session.status == .busy)
    #expect(snapshot.summary.workingCount == 1)
}

@Test func aChildWrittenBetweenTheTwoStartsIsStillListed() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let startA = FixtureHome.now.addingTimeInterval(-3600).timeIntervalSince1970 * 1000
    let startB = FixtureHome.now.addingTimeInterval(-60).timeIntervalSince1970 * 1000
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"dup","cwd":"/w/a","status":"busy","statusUpdatedAt":\#(Int(startA)),"startedAt":\#(Int(startA))}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"dup","cwd":"/w/a","status":"idle","statusUpdatedAt":\#(Int(startB)),"startedAt":\#(Int(startB))}"#)
    // Last written 10 min ago: after A started, before B did.
    let subagents = "projects/-w-a/dup/subagents/"
    try home.write(subagents + "agent-c0000000000000001.meta.json", #"{"agentType":"general","description":"probe"}"#, age: 600)
    try home.write(subagents + "agent-c0000000000000001.jsonl", #"{"timestamp":"2026-12-06T02:40:00Z"}"# + "\n", age: 600)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [50, 51]), clock: ManualWallClock(FixtureHome.now))

    let session = try #require(scanner.scan().sessions.first)
    #expect(session.children.map(\.id) == ["c0000000000000001"])
}

// MARK: Formats we do not know, and blind scans

@Test func anUnknownStatusIsUncertainAndBlocksTheShutdownButIsNotAnAgent() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/60.json", #"{"pid":60,"sessionId":"old","cwd":"/w/a","status":"idle","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/61.json", #"{"pid":61,"sessionId":"new","cwd":"/w/b","status":"working","statusUpdatedAt":1796525000000}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [60, 61], processes: [
        ProcessEntry(pid: 60, parentPID: 1, commandLine: "claude"), ProcessEntry(pid: 61, parentPID: 1, commandLine: "claude"),
    ]), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    #expect(snapshot.agentCount == 0)
    #expect(snapshot.uncertainCount == 1)
    #expect(!WorkRule.isWorkPresent(snapshot.summary, now: FixtureHome.now, waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(snapshot.summary, now: FixtureHome.now, waitingPatience: 600))
}

@Test func aFileWithoutSessionIDFromALiveClaudeBlocksTheShutdown() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/70.json", #"{"pid":70,"session":{"id":"renamed"},"status":"busy"}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [70]), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    #expect(snapshot.sessions.isEmpty)
    #expect(snapshot.unrecognizedSessionCount == 1)
    #expect(WorkRule.blocksShutdown(snapshot.summary, now: FixtureHome.now, waitingPatience: 600))
}

@Test func aStaleUnparsableFileWhosePidIsNoLongerClaudeDoesNotBlock() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/71.json", #"{"pid":71,"status":"busy"}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [71], claude: []), clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()
    #expect(snapshot.unrecognizedSessionCount == 0)
    #expect(!WorkRule.blocksShutdown(snapshot.summary, now: FixtureHome.now, waitingPatience: 600))
}

@Test func anUnreadableSessionsFolderIsABlindScanAMissingOneIsNot() throws {
    let home = try FixtureHome.empty()
    defer {
        chmod(home.path("sessions"), 0o755)
        home.remove()
    }
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(), clock: ManualWallClock(FixtureHome.now))

    #expect(chmod(home.path("sessions"), 0o000) == 0)
    #expect(scanner.scan().scanFailed)
    #expect(WorkRule.blocksShutdown(scanner.scan().summary, now: FixtureHome.now, waitingPatience: 600))

    chmod(home.path("sessions"), 0o755)
    try FileManager.default.removeItem(at: home.url("sessions"))
    #expect(!scanner.scan().scanFailed)
}

@Test func anEmptyProcessTableIsBlindOnlyWhileASessionIsIdleOrUnknown() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/80.json", #"{"pid":80,"sessionId":"s","cwd":"/w/a","status":"busy","statusUpdatedAt":1796520000000}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [80], processes: []), clock: ManualWallClock(FixtureHome.now))
    #expect(!scanner.scan().scanFailed)

    try home.write("sessions/80.json", #"{"pid":80,"sessionId":"s","cwd":"/w/a","status":"idle","statusUpdatedAt":1796520000000}"#)
    #expect(scanner.scan().scanFailed)
}

// MARK: Suspended sessions

@Test func aStoppedBusySessionIsListedBlocksTheShutdownAndKeepsNothingAwake() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/90.json", #"{"pid":90,"sessionId":"paused","cwd":"/w/a","status":"busy","statusUpdatedAt":1796520000000}"#)
    let table = [ProcessEntry(pid: 90, parentPID: 1, commandLine: "claude")]
    let processes = SwitchableProcesses(FakeProcessInspector(alive: [90], processes: table, stopped: [90]))
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: ManualWallClock(FixtureHome.now))

    let stopped = scanner.scan()
    let session = try #require(stopped.session(pid: 90))
    #expect(session.suspended)
    #expect(stopped.workingSessions.map(\.pid) == [90], "still listed")
    #expect(!WorkRule.isHoldWorkPresent(stopped.summary, now: FixtureHome.now, waitingPatience: 600))
    #expect(WorkRule.isWorkPresent(stopped.summary, now: FixtureHome.now, waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(stopped.summary, now: FixtureHome.now, waitingPatience: 600))
    let popover = PopoverState(
        snapshot: stopped, policy: .initial, settings: .defaults, power: .unknown, now: FixtureHome.now,
        launchAtLogin: false, dryRun: false)
    #expect(popover.sessions.first?.note == "suspended")
    #expect(Language.withLanguage(.french) { popover.sessions.first?.note } == "suspendue")

    // SIGCONT: back to hold-work.
    processes.set(FakeProcessInspector(alive: [90], processes: table))
    let resumed = scanner.scan()
    #expect(try #require(resumed.session(pid: 90)).suspended == false)
    #expect(WorkRule.isHoldWorkPresent(resumed.summary, now: FixtureHome.now, waitingPatience: 600))
}

@Test func aStoppedWaitingSessionKeepsNothingAwakeButHoldsTheShutdownOff() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let since = Int(FixtureHome.now.addingTimeInterval(-60).timeIntervalSince1970 * 1000)
    try home.write("sessions/91.json", #"{"pid":91,"sessionId":"asks","cwd":"/w/a","status":"waiting","statusUpdatedAt":\#(since)}"#)
    let scanner = SessionScanner(
        paths: home.paths,
        processes: FakeProcessInspector(alive: [91], processes: [ProcessEntry(pid: 91, parentPID: 1, commandLine: "claude")], stopped: [91]),
        clock: ManualWallClock(FixtureHome.now))
    let summary = scanner.scan().summary
    #expect(!WorkRule.isHoldWorkPresent(summary, now: FixtureHome.now, waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(summary, now: FixtureHome.now, waitingPatience: 600))
}

// MARK: Idle background shells

/// An idle (or busy) session 95 with one background shell 9500 running `child` 9501.
private func shellSession(status: String, home: FixtureHome) throws {
    try home.write("sessions/95.json", #"{"pid":95,"sessionId":"dev","cwd":"/w/dev","status":"\#(status)","statusUpdatedAt":1796520000000}"#)
}

private func shellTable(cpu: TimeInterval, childCPU: TimeInterval = 0) -> FakeProcessInspector {
    FakeProcessInspector(
        alive: [95],
        processes: [
            ProcessEntry(pid: 95, parentPID: 1, commandLine: "claude"),
            ProcessEntry(pid: 9500, parentPID: 95, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/s.sh && eval 'npm run dev'"),
            ProcessEntry(pid: 9501, parentPID: 9500, commandLine: "node server.js"),
        ],
        cpu: [9500: cpu, 9501: childCPU])
}

@Test func aShellWithoutCPUForThirtyOneMinutesUnderAnIdleSessionKeepsNothingAwakeButBlocksTheShutdown() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try shellSession(status: "idle", home: home)
    let processes = SwitchableProcesses(shellTable(cpu: 0.2, childCPU: 5))
    let clock = ManualWallClock(FixtureHome.now)
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: clock)

    // Seen for the first time: active.
    let first = scanner.scan()
    #expect(try #require(first.session(pid: 95)).idleShellCount == 0)
    #expect(WorkRule.isHoldWorkPresent(first.summary, now: clock.now(), waitingPatience: 600))

    // A little CPU (under 2 s per 5 min) for 31 min: idle.
    for minute in 1...31 {
        clock.advance(by: 60)
        processes.set(shellTable(cpu: 0.2 + Double(minute) * 0.01, childCPU: 5))
        _ = scanner.scan()
    }
    let idle = scanner.scan()
    let session = try #require(idle.session(pid: 95))
    #expect(session.backgroundShellCount == 1)
    #expect(session.idleShellCount == 1)
    #expect(session.activeShellCount == 0)
    #expect(session.isWorking, "still listed")
    #expect(!WorkRule.isHoldWorkPresent(idle.summary, now: clock.now(), waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(idle.summary, now: clock.now(), waitingPatience: 600))
    let report = StatusReport(app: .running, snapshot: idle, now: clock.now(), policy: .initial)
    #expect(report.sessions.first?.idleShells == 1)
    #expect(report.sessions.first?.activeShells == 0)

    // CPU again in the subtree (the server got a request): active at once.
    processes.set(shellTable(cpu: 0.6, childCPU: 8))
    clock.advance(by: 60)
    #expect(try #require(scanner.scan().session(pid: 95)).idleShellCount == 0)
}

@Test func aShellWithSteadyCPUStaysHoldWork() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try shellSession(status: "idle", home: home)
    let processes = SwitchableProcesses(shellTable(cpu: 1))
    let clock = ManualWallClock(FixtureHome.now)
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: clock)
    _ = scanner.scan()
    for minute in 1...90 {
        clock.advance(by: 60)
        processes.set(shellTable(cpu: 1, childCPU: Double(minute) * 1.5))  // a build in the subtree
        let snapshot = scanner.scan()
        #expect(try #require(snapshot.session(pid: 95)).idleShellCount == 0, "minute \(minute)")
        #expect(WorkRule.isHoldWorkPresent(snapshot.summary, now: clock.now(), waitingPatience: 600))
    }
}

@Test func aBusySessionCountsAllItsShells() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try shellSession(status: "busy", home: home)
    let clock = ManualWallClock(FixtureHome.now)
    let scanner = SessionScanner(paths: home.paths, processes: shellTable(cpu: 1), clock: clock)
    _ = scanner.scan()
    clock.advance(by: 3 * 3600)
    let snapshot = scanner.scan()
    let session = try #require(snapshot.session(pid: 95))
    #expect(session.idleShellCount == 0)
    #expect(session.countsForHolds)
    #expect(WorkRule.isHoldWorkPresent(snapshot.summary, now: clock.now(), waitingPatience: 600))
}

@Test func subtreeCPUAddsDescendantsAndSurvivesCycles() {
    let children: [Int32: [Int32]] = [1: [2, 3], 2: [4], 4: [1]]
    let cpu: [Int32: TimeInterval] = [1: 1, 2: 2, 4: 4]
    #expect(ShellCounter.subtreeCPU(of: 1, children: children, cpu: { cpu[$0] }) == 7)
    #expect(ShellCounter.subtreeCPU(of: 9, children: children, cpu: { cpu[$0] }) == nil)
}

/// Records the roots the scanner asks argv for.
final class RootRecordingProcesses: ProcessInspecting {
    let inner: FakeProcessInspector
    private let roots = Mutex<[Set<Int32>]>([])

    init(_ inner: FakeProcessInspector) { self.inner = inner }

    var askedRoots: [Set<Int32>] { roots.withLock { $0 } }

    func isAlive(pid: Int32) -> Bool { inner.isAlive(pid: pid) }
    func isClaude(pid: Int32, procStart: String?) -> Bool { inner.isClaude(pid: pid, procStart: procStart) }
    func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        self.roots.withLock { $0.append(roots) }
        return inner.listProcesses(argumentsUnder: roots)
    }
    func isStopped(pid: Int32) -> Bool { inner.isStopped(pid: pid) }
    func cpuTime(pid: Int32) -> TimeInterval? { inner.cpuTime(pid: pid) }
}

@Test func argumentsAreAskedOnlyUnderTheLiveSessionsAndTheirShellsStillCount() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/50.json", #"{"pid":50,"sessionId":"a","cwd":"/w/a","status":"idle","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/51.json", #"{"pid":51,"sessionId":"b","cwd":"/w/b","status":"busy","statusUpdatedAt":1796520000000}"#)
    try home.write("sessions/70.json", #"{"pid":70,"sessionId":"gone","cwd":"/w/c","status":"busy","statusUpdatedAt":1796520000000}"#)
    let processes = RootRecordingProcesses(FakeProcessInspector(alive: [50, 51], processes: [
        ProcessEntry(pid: 50, parentPID: 1, commandLine: "claude"),
        ProcessEntry(pid: 51, parentPID: 1, commandLine: "claude"),
        ProcessEntry(pid: 6000, parentPID: 50, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'make'"),
        ProcessEntry(pid: 6001, parentPID: 6000, commandLine: "make"),
        ProcessEntry(pid: 7000, parentPID: 1, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-2.sh"),
    ], cpu: [6000: 1, 6001: 1]))
    let scanner = SessionScanner(paths: home.paths, processes: processes, clock: ManualWallClock(FixtureHome.now))

    let snapshot = scanner.scan()

    #expect(processes.askedRoots == [[50, 51]])
    #expect(snapshot.session(pid: 50)?.backgroundShellCount == 1)
    #expect(snapshot.session(pid: 50)?.isWorking == true)
    #expect(snapshot.session(pid: 51)?.backgroundShellCount == 0)
}
