import LastTrackCore
@testable import LastTrackScan
import Darwin
import Foundation
import Testing

// MARK: Lines and the per-file state

private func parse(_ line: String) -> CodexLine {
    Data(line.utf8).withUnsafeBytes { CodexLine.parse($0) }
}

@Test func rolloutLinesAreReducedToTheirRoutingFields() {
    #expect(parse(Rollout.meta(id: "11111111-1111-4111-8111-111111111111", cwd: "/w/proj"))
        == .meta(id: "11111111-1111-4111-8111-111111111111", cwd: "/w/proj", isSubagent: false))
    #expect(parse(Rollout.started("t1")) == .turnStarted(id: "t1", at: .iso("2026-12-06T02:50:00Z")))
    #expect(parse(Rollout.complete("t1")) == .turnEnded(id: "t1", at: .iso("2026-12-06T02:55:00Z")))
    #expect(parse(Rollout.aborted("t1")) == .turnEnded(id: "t1", at: .iso("2026-12-06T02:56:00Z")))
    #expect(parse(Rollout.item) == .other)
    #expect(parse(Rollout.tokens) == .other)
    #expect(parse(#"{"type":"turn_context","payload":{}}"#) == .other)
}

@Test func aStartWithoutALineTimeFallsBackToStartedAt() {
    #expect(parse(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t","started_at":1796525400}}"#)
        == .turnStarted(id: "t", at: Date(timeIntervalSince1970: 1_796_525_400)))
    #expect(parse(#"{"type":"event_msg","payload":{"type":"task_started"}}"#) == .turnStarted(id: nil, at: nil))
}

@Test func linesOfAnotherFormatAreUnrecognized() {
    #expect(parse("not json") == .unrecognized)
    #expect(parse(#"{"kind":"task_started","turn":"t1"}"#) == .unrecognized, "a needle in an unknown shape")
    #expect(parse(#"{"timestamp":"x","type":"something_new","payload":{}}"#) == .unrecognized)
    #expect(parse(#"{"type": "event_msg", "payload": {"type": "agent_message"}}"#) == .unrecognized, "not Codex's compact form")
    #expect(parse(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t"#) == .unrecognized, "cut short")
}

@Test func aSubagentThreadIsRecognizedByItsSource() {
    #expect(parse(Rollout.meta(id: "a", cwd: "/w", source: #"{"subagent":{"parent":"p"}}"#))
        == .meta(id: "a", cwd: "/w", isSubagent: true))
    #expect(parse(Rollout.meta(id: "a", cwd: "/w", source: #""exec""#)) == .meta(id: "a", cwd: "/w", isSubagent: false))
}

@Test func openTurnsFollowStartsAndEnds() {
    let fallback = FixtureHome.now
    var state = CodexRolloutState(inode: 1)
    state.apply(.turnStarted(id: "t1", at: .iso("2026-12-06T02:00:00Z")), fallback: fallback)
    #expect(state.hasOpenTurn)
    state.apply(.turnEnded(id: "other", at: nil), fallback: fallback)
    #expect(state.hasOpenTurn, "an end for another turn leaves this one open")
    state.apply(.turnEnded(id: "t1", at: .iso("2026-12-06T02:10:00Z")), fallback: fallback)
    #expect(!state.hasOpenTurn)
    #expect(state.lastEndedAt == .iso("2026-12-06T02:10:00Z"))

    state.apply(.turnStarted(id: "t2", at: nil), fallback: fallback)
    #expect(state.openTurns == ["t2": fallback], "a line without a time takes the file's")
    state.apply(.turnStarted(id: "t3", at: .iso("2026-12-06T02:20:00Z")), fallback: fallback)
    #expect(state.openTurns == ["t3": .iso("2026-12-06T02:20:00Z")], "one turn at a time: a start ends an unfinished one")
    state.apply(.turnEnded(id: nil, at: nil), fallback: fallback)
    #expect(!state.hasOpenTurn, "an end without an id ends what is open")

    state.apply(.turnStarted(id: nil, at: nil), fallback: fallback)
    state.apply(.turnEnded(id: "t9", at: nil), fallback: fallback)
    #expect(!state.hasOpenTurn, "a turn without an id is ended by any end")
}

@Test func theFormatIsUnknownOnlyWhenNothingWasRecognized() {
    var state = CodexRolloutState(inode: 1)
    #expect(!state.isUnknownFormat, "nothing read yet")
    state.apply(.unrecognized, fallback: FixtureHome.now)
    #expect(state.isUnknownFormat)
    state.apply(.other, fallback: FixtureHome.now)
    #expect(!state.isUnknownFormat)
}

@Test func theSessionIDIsTakenFromTheFileNameWhenTheMetaHasNone() {
    #expect(CodexRolloutState.sessionID(fromFileName: Rollout.fileName("01A23794-C8D2-7020-8703-2787828980CF"))
        == "01a23794-c8d2-7020-8703-2787828980cf")
    #expect(CodexRolloutState.sessionID(fromFileName: "rollout-short.jsonl") == nil)
    #expect(CodexRolloutState.sessionID(fromFileName: "other-01a23794-c8d2-7020-8703-2787828980cf.jsonl") == nil)
}

// MARK: The provider

@Suite struct CodexProviderTests {
    static let id = "c0de0000-0000-4000-8000-000000000001"
    static let file = CodexHome.day + Rollout.fileName(id)
    static let started = FixtureHome.now.addingTimeInterval(-3600)

    let codex: CodexHome
    let processes: ProviderProcesses

    init() throws {
        codex = try CodexHome.make()
        processes = ProviderProcesses(Self.inspector())
    }

    /// A shell running `node .../codex.js`, which runs the native `codex` (pid 70), with a helper.
    static func inspector(cpu: TimeInterval = 10, codexStart: Date = started, extra: [ProcessEntry] = []) -> FakeProcessInspector {
        FakeProcessInspector(
            alive: [68, 69, 70, 71],
            processes: [
                ProcessEntry(pid: 68, parentPID: 1, commandLine: "zsh"),
                ProcessEntry(pid: 69, parentPID: 68, commandLine: "node"),
                ProcessEntry(pid: 70, parentPID: 69, commandLine: "codex"),
                ProcessEntry(pid: 71, parentPID: 70, commandLine: "codex-code-mode-"),
            ] + extra,
            cpu: [70: cpu, 71: 1],
            startTimes: [70: codexStart, 69: codexStart],
            workingDirectories: [70: "/w/launch"])
    }

    func provider(quietAge: TimeInterval = Tunables.busyBackstopAge) -> CodexRolloutProvider {
        CodexRolloutProvider(paths: codex.paths, table: ProcessTableSource(processes: processes), quietAge: quietAge)
    }

    func scan(_ provider: CodexRolloutProvider, at now: Date = FixtureHome.now, claimed: Set<Int32> = []) -> AgentProviderResult {
        provider.scan(AgentScanContext(now: now, settings: ScanSettings(), claimedPIDs: claimed))
    }

    @Test func anOpenTurnThatIsBeingWrittenIsBusy() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/my-proj"), Rollout.started("t1"), Rollout.item])
        let result = scan(provider())
        let session = try #require(result.sessions.first)
        #expect(result.sessions.count == 1)
        #expect(session.id == Self.id && session.pid == 70)
        #expect(session.status == .busy && session.isWorking && session.countsForHolds)
        #expect(session.name == "my-proj" && session.cwd == "/w/my-proj")
        #expect(session.kind == .codex && session.source == .rollout && session.profile == nil)
        #expect(session.since == .iso("2026-12-06T02:50:00Z"))
        #expect(result.claimedPIDs == [69, 70, 71], "the native binary, its helper and its launcher")
        #expect(result.uncertainCount == 0 && !result.failed)
    }

    @Test func aClosedTurnIsIdleAndAnAbortedOneToo() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1"), Rollout.complete("t1")])
        let provider = provider()
        let idle = try #require(scan(provider).sessions.first)
        #expect(idle.status == .idle && !idle.isWorking && !idle.isUncertain)
        #expect(idle.since == .iso("2026-12-06T02:55:00Z"))

        try codex.append(Self.file, Rollout.started("t2") + "\n" + Rollout.aborted("t2") + "\n")
        #expect(try #require(scan(provider).sessions.first).status == .idle)
    }

    @Test func anOpenTurnWithNoSignOfLifeIsUncertain() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], age: 3600)
        let provider = provider()
        #expect(try #require(scan(provider).sessions.first).status == .busy, "a process seen for the first time is active")

        // Six minutes later: the file has not grown and the process tree used no CPU, as during a
        // long reasoning step or a quiet network-bound tool. Still busy: it keeps the Mac awake.
        let six = try #require(scan(provider, at: FixtureHome.now.addingTimeInterval(360)).sessions.first)
        #expect(six.status == .busy && six.countsForHolds)
        #expect(try #require(scan(provider, at: FixtureHome.now.addingTimeInterval(29 * 60)).sessions.first).status == .busy)

        // Past the busy backstop with no sign of life at all: uncertain.
        let later = FixtureHome.now.addingTimeInterval(Tunables.busyBackstopAge + 60)
        let quiet = try #require(scan(provider, at: later).sessions.first)
        #expect(quiet.status == .unknown && quiet.isUncertain && !quiet.countsForHolds)

        // The process works again.
        processes.set(Self.inspector(cpu: 20))
        #expect(try #require(scan(provider, at: later.addingTimeInterval(2)).sessions.first).status == .busy)
    }

    @Test func aRecentWriteIsASignOfLifeWithoutCPU() throws {
        defer { codex.remove() }
        processes.set(Self.inspector())
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], age: 3600)
        let provider = provider()
        _ = scan(provider)
        try codex.append(Self.file, Rollout.item + "\n", age: -350)  // written just before the later pass
        let later = FixtureHome.now.addingTimeInterval(360)
        #expect(try #require(scan(provider, at: later).sessions.first).status == .busy)
    }

    @Test func aCPUThatCannotBeReadIsNoSignOfLife() throws {
        defer { codex.remove() }
        processes.update { $0.cpu = [:] }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], age: 3600)
        #expect(try #require(scan(provider()).sessions.first).status == .unknown)
    }

    @Test func nothingIsReadWithoutALiveCodex() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        processes.set(FakeProcessInspector(alive: [5], processes: [ProcessEntry(pid: 5, parentPID: 1, commandLine: "zsh")]))
        let provider = provider()
        #expect(scan(provider) == .empty)
        #expect(provider.lastStatistics.opened.isEmpty)
    }

    @Test func aFileLastWrittenBeforeTheProcessStartedIsNotItsSession() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], age: 2 * 3600)
        let provider = provider()
        let result = scan(provider)
        #expect(result.sessions.isEmpty && result.claimedPIDs.isEmpty, "left to the process-only watcher")
        #expect(provider.lastStatistics.opened.isEmpty)
    }

    @Test func aCodexUnderAClaimedProcessIsSkipped() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        #expect(scan(provider(), claimed: [68]) == .empty, "a Claude session's Bash ran it")
    }

    @Test func onlyAppendedBytesAreReadAndAPartialLastLineWaits() throws {
        defer { codex.remove() }
        let complete = Rollout.complete("t1")
        let cut = complete.index(complete.startIndex, offsetBy: 30)
        try codex.write(
            Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], partialTail: String(complete[..<cut]))
        let provider = provider()
        #expect(try #require(scan(provider).sessions.first).status == .busy, "the cut end is not read yet")
        #expect(provider.lastStatistics.bytesRead > 0)

        #expect(try #require(scan(provider).sessions.first).status == .busy)
        #expect(provider.lastStatistics.bytesRead == 30, "only the waiting partial line is read again")

        let rest = String(complete[cut...]) + "\n"
        try codex.append(Self.file, rest)
        #expect(try #require(scan(provider).sessions.first).status == .idle)
        #expect(provider.lastStatistics.bytesRead == complete.utf8.count + 1, "the whole line, once it is whole")
    }

    @Test func aFileThatShrinksOrIsReplacedIsReadAgain() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1"), Rollout.complete("t1")])
        let provider = provider()
        #expect(try #require(scan(provider).sessions.first).status == .idle)
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t2")])
        #expect(try #require(scan(provider).sessions.first).status == .busy)
    }

    @Test func aFileOfAnUnknownFormatLeavesTheProcessToTheWatcher() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [#"{"v":2,"event":"turn.begin"}"#, #"{"v":2,"event":"turn.end"}"#])
        let result = scan(provider())
        #expect(result.sessions.isEmpty && result.claimedPIDs.isEmpty && result.uncertainCount == 0)
    }

    @Test func anUnknownFileBesideAKnownOneIsUncertain() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        try codex.write(CodexHome.day + Rollout.fileName("c0de0000-0000-4000-8000-000000000002"), ["?"])
        let result = scan(provider())
        #expect(result.sessions.count == 1)
        #expect(result.uncertainCount == 1)
    }

    @Test func aCodexWithNoFileYetIsLeftToTheWatcher() throws {
        defer { codex.remove() }
        let result = scan(provider())
        #expect(result == .empty)
    }

    @Test func subagentThreadsAndCompressedArchivesAreSkipped() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        try codex.write(
            CodexHome.day + Rollout.fileName("c0de0000-0000-4000-8000-000000000003"),
            [Rollout.meta(id: "c0de0000-0000-4000-8000-000000000003", cwd: "/w/p", source: #"{"subagent":"review"}"#), Rollout.started("s1")])
        try codex.write(CodexHome.day + Rollout.fileName("c0de0000-0000-4000-8000-000000000004") + ".zst", ["\u{28}\u{b5}"])
        let result = scan(provider())
        #expect(result.sessions.map(\.id) == [Self.id])
    }

    @Test func aFileWithoutMetaIsNamedAfterTheProcessFolder() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.started("t1")])
        let session = try #require(scan(provider()).sessions.first)
        #expect(session.id == Self.id, "from the file name")
        #expect(session.name == "launch" && session.cwd == "/w/launch")
    }

    @Test func twoCodexProcessesEachGetTheFileOfTheirFolder() throws {
        defer { codex.remove() }
        let second = Self.started.addingTimeInterval(600)
        processes.set(FakeProcessInspector(
            alive: [70, 80],
            processes: [
                ProcessEntry(pid: 70, parentPID: 1, commandLine: "codex"),
                ProcessEntry(pid: 80, parentPID: 1, commandLine: "codex"),
            ],
            cpu: [70: 1, 80: 1], startTimes: [70: Self.started, 80: second],
            workingDirectories: [70: "/w/one", 80: "/w/two"]))
        let otherID = "c0de0000-0000-4000-8000-000000000005"
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/one"), Rollout.started("t1")])
        try codex.write(CodexHome.day + Rollout.fileName(otherID), [Rollout.meta(id: otherID, cwd: "/w/two"), Rollout.started("t1")])
        let owners = Dictionary(uniqueKeysWithValues: scan(provider()).sessions.map { ($0.id, $0.pid) })
        #expect(owners == [Self.id: 70, otherID: 80])
    }

    // MARK: Files matched by what each Codex holds open

    @Test func aFileNoLiveCodexHoldsOpenIsAnEndedSession() throws {
        defer { codex.remove() }
        // A Claude session's `codex exec` was killed mid-turn: its file has an open turn and was
        // written after pid 70 started, but pid 70 holds only its own file.
        let execID = "c0de0000-0000-4000-8000-00000000000e"
        let execFile = CodexHome.day + Rollout.fileName(execID)
        try codex.write(execFile, [Rollout.meta(id: execID, cwd: "/w/repo", source: #""exec""#), Rollout.started("x1")], age: 600)
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/repo"), Rollout.started("t1"), Rollout.complete("t1")])
        processes.update { $0.openFilePaths = [70: ["/dev/null", codex.path(Self.file)]] }
        let provider = provider()
        let result = scan(provider)
        #expect(result.sessions.map(\.id) == [Self.id])
        #expect(result.uncertainCount == 0 && !result.sessions.contains(where: \.isUncertain))
        #expect(!provider.lastStatistics.opened.contains(codex.path(execFile)), "never read")

        // Holding nothing at all: no session, the process is left to the watcher.
        processes.update { $0.openFilePaths = [70: []] }
        #expect(scan(provider) == .empty)
    }

    @Test func twoCodexProcessesInOneFolderEachGetTheFileTheyHold() throws {
        defer { codex.remove() }
        let second = Self.started.addingTimeInterval(600)
        let otherID = "c0de0000-0000-4000-8000-00000000000b"
        let other = CodexHome.day + Rollout.fileName(otherID)
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/repo"), Rollout.started("t1")])
        try codex.write(other, [Rollout.meta(id: otherID, cwd: "/w/repo"), Rollout.started("t1")])
        var inspector = FakeProcessInspector(
            alive: [70, 80],
            processes: [
                ProcessEntry(pid: 70, parentPID: 1, commandLine: "codex"),
                ProcessEntry(pid: 80, parentPID: 1, commandLine: "codex"),
            ],
            cpu: [70: 1, 80: 1], startTimes: [70: Self.started, 80: second],
            workingDirectories: [70: "/w/repo", 80: "/w/repo"])
        inspector.openFilePaths = [70: [codex.path(Self.file)], 80: [codex.path(other)]]
        processes.set(inspector)
        let result = scan(provider())
        let owners = Dictionary(uniqueKeysWithValues: result.sessions.map { ($0.id, $0.pid) })
        #expect(owners == [Self.id: 70, otherID: 80])
        #expect(result.claimedPIDs == [70, 80], "both claimed: no process-only duplicate")
    }

    @Test func aHeldFileCountsEvenWhenWrittenBeforeTheProcessStarted() throws {
        defer { codex.remove() }
        // `codex resume` reopens an older session's file.
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")], age: 2 * 3600)
        processes.update { $0.openFilePaths = [71: [codex.path(Self.file)], 70: []] }
        let session = try #require(scan(provider()).sessions.first)
        #expect(session.id == Self.id && session.pid == 70, "held by the helper below the instance")
    }

    @Test func aHeldRolloutOutsideTheSessionsFolderIsNeverRead() throws {
        defer { codex.remove() }
        let outside = codex.home.root.appending(path: "elsewhere/" + Rollout.fileName(Self.id))
        try FileManager.default.createDirectory(at: outside.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((Rollout.started("t1") + "\n").utf8).write(to: outside)
        processes.update { $0.openFilePaths = [70: [outside.path(percentEncoded: false)]] }
        let provider = provider()
        #expect(scan(provider) == .empty)
        #expect(provider.lastStatistics.opened.isEmpty)
    }

    // MARK: Cost

    @Test func withEveryOpenFileListedNoDayFolderIsWalked() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        for index in 0..<20 {
            try codex.write("sessions/2025/03/\(String(format: "%02d", index + 1))/" + Rollout.fileName("old-\(index)"), ["{}"], age: 400 * 86_400)
        }
        processes.update { $0.openFilePaths = [70: [codex.path(Self.file)]] }
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.id])
        #expect(provider.lastStatistics.statted == 0)
    }

    @Test func dayFoldersOlderThanTheProcessesAreSkippedWhenOpenFilesCannotBeListed() throws {
        defer { codex.remove() }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        // Last written after the process started, but in a folder dated long before it: never stat'ed.
        let old = "sessions/2025/03/01/" + Rollout.fileName("c0de0000-0000-4000-8000-0000000000aa")
        try codex.write(old, [Rollout.meta(id: "c0de0000-0000-4000-8000-0000000000aa", cwd: "/w/p"), Rollout.started("t1")])
        for index in 0..<20 {
            try codex.write("sessions/2025/04/\(String(format: "%02d", index + 1))/" + Rollout.fileName("old-\(index)"), ["{}"], age: 400 * 86_400)
        }
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.id])
        #expect(provider.lastStatistics.statted == 1, "only today's folder")
        #expect(!provider.lastStatistics.opened.contains(codex.path(old)))
    }

    @Test func anEmptyProcessTableIsBlindWhenCodexIsInstalled() throws {
        defer { codex.remove() }
        processes.set(FakeProcessInspector())
        #expect(scan(provider()).failed)
        try FileManager.default.removeItem(at: codex.codex)
        #expect(!scan(provider()).failed, "no Codex folder: nothing to be blind to")
    }

    @Test func anUnreadableSessionsFolderLeavesTheProcessToTheWatcher() throws {
        defer {
            chmod(codex.path("sessions"), 0o755)
            codex.remove()
        }
        try codex.write(Self.file, [Rollout.meta(id: Self.id, cwd: "/w/p"), Rollout.started("t1")])
        chmod(codex.path("sessions"), 0)
        let result = scan(provider())
        #expect(result.sessions.isEmpty && result.claimedPIDs.isEmpty)
    }
}
