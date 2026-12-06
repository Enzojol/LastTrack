import AgentWakeCore
import AgentWakeScan
import Foundation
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
