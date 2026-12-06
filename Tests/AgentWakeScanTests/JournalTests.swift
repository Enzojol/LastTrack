import AgentWakeCore
@testable import AgentWakeScan
import Foundation
import Testing

private func started(_ id: String, _ key: String) -> String {
    #"{"type":"started","agentId":"\#(id)","key":"\#(key)","label":"step"}"#
}

private func failed(_ id: String, _ key: String) -> String {
    #"{"type":"failed","agentId":"\#(id)","key":"\#(key)","error":"synthetic"}"#
}

private func result(_ key: String, id: String? = nil) -> String {
    let agent = id.map { #","agentId":"\#($0)""# } ?? ""
    return #"{"type":"result","key":"\#(key)""# + agent + #","result":{"ok":true}}"#
}

/// Agent ids still running after replaying `lines` through a journal cache entry.
private func running(_ lines: [String]) -> [String] {
    var entry = JournalCacheEntry(inode: 1)
    for line in lines {
        let bytes = Array(line.utf8)
        bytes.withUnsafeBytes { buffer in
            if let event = JournalEvent.parse(buffer) { entry.apply(event) }
        }
    }
    return entry.started.filter { !entry.isFinished($0) }.map(\.id)
}

@Test func failedLineIsParsedAndUnknownTypesStayOther() {
    func kind(_ line: String) -> JournalEvent.Kind? {
        Array(line.utf8).withUnsafeBytes { JournalEvent.parse($0)?.kind }
    }
    #expect(kind(failed("A", "k")) == .failed)
    #expect(kind(#"{"type":"retrying","agentId":"A"}"#) == .other)
}

@Test func aFailedAgentEndsButItsRetryUnderTheSameKeyIsListed() {
    #expect(running([started("A", "k"), failed("A", "k"), started("B", "k")]) == ["B"])
}

@Test func aFailedAgentAloneIsNotListed() {
    #expect(running([started("A", "k"), failed("A", "k")]).isEmpty)
}

@Test func aNewStartAfterAResultForItsKeyIsListed() {
    #expect(running([started("A", "k"), result("k"), started("B", "k")]) == ["B"])
    #expect(running([started("A", "k"), result("k", id: "A"), started("B", "k")]) == ["B"])
}

@Test func aFailedThenRetriedAgentIsListedByTheScanner() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let session = "44444444-0000-4000-8000-000000000004"
    try home.write("sessions/45.json", #"{"pid":45,"sessionId":"\#(session)","cwd":"/w/r","status":"busy"}"#)
    let journal = "projects/-w-r/\(session)/subagents/workflows/wf_retry/journal.jsonl"
    try home.write(journal, [started("r1", "v2:k1"), failed("r1", "v2:k1")].joined(separator: "\n") + "\n")
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [45]), clock: ManualWallClock(FixtureHome.now))

    #expect(try #require(scanner.scan().session(pid: 45)).children.isEmpty)

    try home.append(journal, started("r2", "v2:k1") + "\n")

    #expect(try #require(scanner.scan().session(pid: 45)).children.map(\.id) == ["r2"])
}

@Test func anAgentStoppedByTheUserIsNotListedUntilItIsResumed() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    let session = "55555555-0000-4000-8000-000000000005"
    try home.write("sessions/46.json", #"{"pid":46,"sessionId":"\#(session)","cwd":"/w/s","status":"busy"}"#)
    let meta = "projects/-w-s/\(session)/subagents/agent-s0000000000000001.meta.json"
    try home.write(meta, #"{"agentType":"general-purpose","description":"stopped one","stoppedByUser":true}"#)
    let scanner = SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [46]), clock: ManualWallClock(FixtureHome.now))

    #expect(try #require(scanner.scan().session(pid: 46)).children.isEmpty)

    // A resume rewrites the meta without the flag.
    try home.write(meta, #"{"agentType":"general-purpose","description":"stopped one, resumed"}"#)

    #expect(try #require(scanner.scan().session(pid: 46)).children.map(\.id) == ["s0000000000000001"])
}

@Test func stoppedByUserIsParsedAndCountsAsDone() throws {
    let stopped = try #require(AgentMeta.parse(Data(#"{"stoppedByUser":true,"sweptByStop":true}"#.utf8)))
    #expect(stopped.isDone)
    #expect(!stopped.finished)
    let swept = try #require(AgentMeta.parse(Data(#"{"sweptByStop":true}"#.utf8)))
    #expect(!swept.isDone)
}
