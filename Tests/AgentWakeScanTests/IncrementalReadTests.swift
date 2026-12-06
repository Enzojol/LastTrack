import AgentWakeCore
@testable import AgentWakeScan
import Foundation
import Testing

private let sessionID = "33333333-0000-4000-8000-000000000003"
private let transcript = "projects/-w-t/\(sessionID).jsonl"

private func titleLine(_ title: String) -> String {
    #"{"type":"ai-title","sessionId":"\#(sessionID)","aiTitle":"\#(title)"}"# + "\n"
}

private func messageLine(_ index: Int) -> String {
    #"{"type":"assistant","timestamp":"2026-12-06T02:00:00.000Z","message":{"content":"synthetic \#(index)"}}"# + "\n"
}

private func makeHome() throws -> FixtureHome {
    let home = try FixtureHome.empty()
    try home.write("sessions/44.json", #"{"pid":44,"sessionId":"\#(sessionID)","cwd":"/w/t","name":"t-1","nameSource":"derived","status":"busy"}"#)
    return home
}

private func scanner(_ home: FixtureHome) -> SessionScanner {
    SessionScanner(paths: home.paths, processes: FakeProcessInspector(alive: [44]), clock: ManualWallClock(FixtureHome.now))
}

@Test func unchangedTranscriptIsNotReadAgain() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, (0..<500).map(messageLine).joined() + titleLine("Premier"))
    let scanner = scanner(home)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Premier")
    #expect(scanner.lastStatistics.bytesRead > 20_000)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Premier")
    #expect(scanner.lastStatistics.bytesRead == 0)
    #expect(scanner.lastStatistics.opened.isEmpty)
}

@Test func onlyAppendedBytesAreRead() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, (0..<500).map(messageLine).joined() + titleLine("Premier"))
    let scanner = scanner(home)
    _ = scanner.scan()

    let appended = messageLine(501) + titleLine("Second")
    try home.append(transcript, appended)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Second")
    #expect(scanner.lastStatistics.bytesRead == appended.utf8.count)
}

@Test func titleKeptWhenAppendedLinesHaveNone() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, titleLine("Premier"))
    let scanner = scanner(home)
    _ = scanner.scan()

    try home.append(transcript, messageLine(1) + messageLine(2))

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Premier")
}

@Test func partialTrailingLineIsReadOnceComplete() throws {
    let home = try makeHome()
    defer { home.remove() }
    let line = titleLine("Complet")
    let half = line.utf8.count / 2
    try home.write(transcript, messageLine(0) + String(decoding: Array(line.utf8.prefix(half)), as: UTF8.self))
    let scanner = scanner(home)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "t-1")

    try home.append(transcript, String(decoding: Array(line.utf8.dropFirst(half)), as: UTF8.self))

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Complet")
    #expect(scanner.lastStatistics.bytesRead == line.utf8.count)
}

@Test func replacedTranscriptIsReadFromTheStart() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, (0..<50).map(messageLine).joined() + titleLine("Ancien"))
    let scanner = scanner(home)
    #expect(try #require(scanner.scan().session(pid: 44)).name == "Ancien")

    try FileManager.default.removeItem(at: home.url(transcript))
    try home.write(transcript, messageLine(0))

    #expect(try #require(scanner.scan().session(pid: 44)).name == "t-1")
}

@Test func longLinesAreSkippedWithoutHidingTheTitle() throws {
    let home = try makeHome()
    defer { home.remove() }
    let huge = #"{"type":"user","message":{"content":""# + String(repeating: "x", count: 600_000) + "\"}}\n"
    try home.write(transcript, titleLine("Avant") + huge + titleLine("Après") + huge)
    let scanner = scanner(home)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Après")
}

@Test func aiTitleTextInsideAnotherLineIsIgnored() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, titleLine("Vrai") + #"{"type":"user","kind":"ai-title","aiTitle":"Faux"}"# + "\n")
    let scanner = scanner(home)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Vrai")
}

@Test func staleSubagentFilesAreOnlyStatted() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let beta = "projects/-Users-test-elsewhere/bbbb2222-0000-4000-8000-000000000202/subagents/"
    let alpha = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101/subagents/"

    _ = scanner.scan()
    let opened = scanner.lastStatistics.opened

    // Silent under an idle parent: decided from stat alone.
    #expect(!opened.contains(home.path(beta + "agent-b0000000000000002.meta.json")))
    #expect(!opened.contains(home.path(beta + "agent-b0000000000000002.jsonl")))
    #expect(!opened.contains(home.path(beta + "workflows/wf_idle/agent-b1000000000000002.jsonl")))
    // Written before the session process started.
    #expect(!opened.contains(home.path(alpha + "agent-a0000000000000006.meta.json")))
    // A completed run is skipped on the summary's presence.
    #expect(!opened.contains(home.path(alpha + "workflows/wf_done/journal.jsonl")))
    // The journal label is enough: the workflow meta is not opened.
    #expect(!opened.contains(home.path(alpha + "workflows/wf_run1/agent-a1000000000000002.meta.json")))
    // Sanity: what decides is opened.
    #expect(opened.contains(home.path(alpha + "agent-a0000000000000001.meta.json")))
    #expect(opened.contains(home.path(alpha + "workflows/wf_run1/journal.jsonl")))
}

@Test func secondScanOfAnUnchangedTreeOpensNothing() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let first = scanner.scan()

    let second = scanner.scan()

    #expect(second == first)
    #expect(scanner.lastStatistics.opened.isEmpty)
    #expect(scanner.lastStatistics.bytesRead == 0)
}

@Test func changedMetaIsReadAgain() throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let meta = "projects/-Users-test-Code-alpha/aaaa1111-0000-4000-8000-000000000101/subagents/agent-a0000000000000001.meta.json"
    #expect(try #require(scanner.scan().session(pid: 101)).children.contains { $0.id == "a0000000000000001" })

    try home.write(meta, #"{"agentType":"general-purpose","description":"probe child","finished":true}"#, age: 1)

    #expect(try !#require(scanner.scan().session(pid: 101)).children.contains { $0.id == "a0000000000000001" })
}

@Test func concurrentScansAreSafe() async throws {
    let home = try FixtureHome.busyNight()
    defer { home.remove() }
    let scanner = SessionScanner(
        paths: home.paths, processes: FixtureProcesses.busyNight, clock: ManualWallClock(FixtureHome.now))
    let expected = scanner.scan()

    let results = await withTaskGroup(of: Snapshot.self) { group in
        for _ in 0..<8 { group.addTask { scanner.scan() } }
        return await group.reduce(into: [Snapshot]()) { $0.append($1) }
    }

    #expect(results.allSatisfy { $0 == expected })
}

private func customTitleLine(_ title: String) -> String {
    #"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(sessionID)"}"# + "\n"
}

private func sessionFile(name: String, nameSource: String?) -> String {
    let source = nameSource.map { #","nameSource":"\#($0)""# } ?? ""
    return #"{"pid":44,"sessionId":"\#(sessionID)","cwd":"/w/t","name":"\#(name)""# + source + #","status":"busy"}"#
}

@Test func aRenameBeatsTheAITitleAndALaterRenameWins() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, titleLine("Titre IA") + customTitleLine("Mon   nom"))
    let scanner = scanner(home)

    #expect(try #require(scanner.scan().session(pid: 44)).name == "Mon nom")

    // A later ai-title does not take over a rename; a later rename does.
    try home.append(transcript, titleLine("Autre titre IA"))
    #expect(try #require(scanner.scan().session(pid: 44)).name == "Mon nom")
    try home.append(transcript, customTitleLine("Nouveau nom") + messageLine(1))
    #expect(try #require(scanner.scan().session(pid: 44)).name == "Nouveau nom")
}

@Test func aRenameBeatsAUserGivenName() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write("sessions/44.json", sessionFile(name: "nom donné", nameSource: "user"))
    try home.write(transcript, customTitleLine("Renommée"))

    #expect(try #require(scanner(home).scan().session(pid: 44)).name == "Renommée")
}

@Test func aUserGivenNameBeatsTheAITitleAndADerivedOneLoses() throws {
    for (source, expected) in [("user", "nom donné"), ("peer", "nom donné"), (nil, "nom donné"), ("derived", "Titre IA")] {
        let home = try makeHome()
        defer { home.remove() }
        try home.write("sessions/44.json", sessionFile(name: "nom donné", nameSource: source))
        try home.write(transcript, titleLine("Titre IA"))

        #expect(try #require(scanner(home).scan().session(pid: 44)).name == expected, "nameSource \(source ?? "absent")")
    }
}

@Test func anEmptyRenameIsIgnored() throws {
    let home = try makeHome()
    defer { home.remove() }
    try home.write(transcript, customTitleLine("Gardé") + customTitleLine("  ") + titleLine("Titre IA"))

    #expect(try #require(scanner(home).scan().session(pid: 44)).name == "Gardé")
}
