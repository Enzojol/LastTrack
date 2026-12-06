import LastTrackCore
import Foundation
import Testing

let t0 = Date(timeIntervalSince1970: 1_796_524_340)

/// `body` with French as the current language (task-local: parallel tests are unaffected).
func french<T>(_ body: () throws -> T) rethrows -> T { try Language.withLanguage(.french, body) }

/// French as the table writes it: ordinary spaces before `:` and `%`, fixed by its typography.
func fr(_ text: String) -> String { FrenchTypography.apply(text) }

func session(
    _ id: String, status: SessionStatus, since: Date = t0, children: Int = 0, shells: Int = 0
) -> AgentSession {
    AgentSession(
        id: id, pid: 100, name: id, status: status, since: since, cwd: "/tmp/\(id)",
        backgroundShellCount: shells,
        children: (0..<children).map { AgentChild(id: "\(id)-\($0)", name: "c\($0)", kind: .workflow, since: since + Double($0)) })
}

@Suite struct WorkingRule {
    @Test func busySessionIsWorking() {
        #expect(session("a", status: .busy).isWorking)
    }

    @Test func idleSessionIsNotWorking() {
        #expect(!session("a", status: .idle).isWorking)
    }

    @Test func idleSessionWithRunningChildIsWorking() {
        #expect(session("a", status: .idle, children: 1).isWorking)
    }

    @Test func idleSessionWithBackgroundShellIsWorking() {
        #expect(session("a", status: .idle, shells: 1).isWorking)
    }

    @Test func waitingSessionIsReportedSeparately() {
        let s = session("a", status: .waiting)
        #expect(!s.isWorking)
        #expect(s.isWaiting)
    }

    @Test func waitingSessionWithShellCountsAsWorkingNotWaiting() {
        let s = session("a", status: .waiting, shells: 1)
        #expect(s.isWorking)
        #expect(!s.isWaiting)
    }

    @Test func unknownStatusDecodesAsUnknown() throws {
        let decoded = try JSONDecoder().decode([SessionStatus].self, from: Data(#"["busy","sleepy"]"#.utf8))
        #expect(decoded == [.busy, .unknown])
        #expect(SessionStatus(parsing: nil) == .unknown)
        #expect(SessionStatus(parsing: "idle") == .idle)
    }
}

@Suite struct SnapshotCounts {
    let snapshot = Snapshot(takenAt: t0, sessions: [
        session("busy", status: .busy, children: 9),
        session("idle", status: .idle),
        session("shell", status: .idle, shells: 2),
        session("wait", status: .waiting, since: t0 - 30),
    ])

    @Test func agentCountIsWorkingSessionsPlusChildren() {
        #expect(snapshot.workingSessions.map(\.id) == ["busy", "shell"])
        #expect(snapshot.agentCount == 11)
    }

    @Test func summaryCarriesWaitingSince() {
        #expect(snapshot.summary == SnapshotSummary(
            workingCount: 2, waiting: [WaitingSession(sessionID: "wait", since: t0 - 30)]))
    }

    @Test func emptySnapshot() {
        let empty = Snapshot.empty(at: t0)
        #expect(empty.agentCount == 0)
        #expect(empty.summary == .none)
    }
}

@Suite struct WorkPresence {
    @Test func workingSessionMeansWork() {
        #expect(WorkRule.isWorkPresent(SnapshotSummary(workingCount: 1), now: t0, waitingPatience: 600))
    }

    @Test func nothingMeansNoWork() {
        #expect(!WorkRule.isWorkPresent(.none, now: t0, waitingPatience: 600))
    }

    @Test func waitingCountsOnlyWithinPatience() {
        let summary = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "w", since: t0)])
        #expect(WorkRule.isWorkPresent(summary, now: t0 + 599, waitingPatience: 600))
        #expect(!WorkRule.isWorkPresent(summary, now: t0 + 600, waitingPatience: 600))
    }
}

let tickingCases: [(Double, String)] = [
    (0, "0 s"), (-5, "0 s"), (45, "45 s"), (59.9, "59 s"), (60, "1 min"), (779, "12 min"),
    (3599, "59 min"), (3600, "1 h 00"), (3840, "1 h 04"), (8100, "2 h 15"), (90000, "25 h 00"),
    (Double.infinity, "0 s"),
]

@Suite struct ElapsedText {
    @Test(arguments: tickingCases)
    func ticking(seconds: Double, expected: String) {
        #expect(ElapsedFormatter.string(seconds: seconds) == expected)
    }

    @Test func betweenDates() {
        #expect(ElapsedFormatter.string(from: t0, to: t0 + 45) == "45 s")
    }

    @Test(arguments: [(45.0, "45 s"), (120.0, "2 min"), (90.0, "1 min 30"), (65.0, "1 min 05"), (3840.0, "1 h 04")])
    func exactDurations(seconds: Double, expected: String) {
        #expect(ElapsedFormatter.duration(seconds: seconds) == expected)
    }
}

@Suite struct PowerValues {
    @Test func thermalGuards() {
        #expect(ThermalLevel.serious.isHot)
        #expect(ThermalLevel.critical.isHot)
        #expect(ThermalLevel.fair.hasCooledDown)
        #expect(ThermalLevel(ProcessInfo.ThermalState.nominal) == .nominal)
    }

    @Test func footerSummary() {
        let onAC = PowerReadings(onBattery: false, batteryPercent: 82, thermal: .nominal, lidClosed: false, sleepDisabled: false)
        #expect(onAC.summary == "Power adapter · 82% · temperature normal")
        #expect(PowerReadings.unknown.summary == "Power adapter · temperature normal")
        #expect(french { onAC.summary } == fr("Secteur · 82 % · température normale"))
        #expect(french { PowerReadings.unknown.summary } == "Secteur · température normale")
    }
}

@Suite struct SeamDoubles {
    @Test func manualClockAdvances() {
        let clock = ManualWallClock(t0)
        clock.advance(by: 2)
        #expect(clock.now() == t0 + 2)
        clock.set(t0)
        #expect(clock.now() == t0)
    }

    @Test func fakeInspector() {
        let fake = FakeProcessInspector(alive: [1, 2], claude: [2], processes: [ProcessEntry(pid: 3, parentPID: 2, commandLine: "zsh")])
        #expect(fake.isAlive(pid: 1))
        #expect(!fake.isClaude(pid: 1, procStart: nil))
        #expect(fake.isClaude(pid: 2, procStart: "x"))
        #expect(!fake.isAlive(pid: 9))
        #expect(fake.listProcesses(argumentsUnder: [2]).count == 1)
    }

    @Test func subtreesFollowTheParentLinksAndSurviveCycles() {
        let table = [
            ProcessEntry(pid: 10, parentPID: 1, commandLine: "claude"),
            ProcessEntry(pid: 11, parentPID: 10, commandLine: "zsh"),
            ProcessEntry(pid: 12, parentPID: 11, commandLine: "make"),
            ProcessEntry(pid: 20, parentPID: 1, commandLine: "other"),
            ProcessEntry(pid: 30, parentPID: 31, commandLine: "a"),
            ProcessEntry(pid: 31, parentPID: 30, commandLine: "b"),
        ]
        #expect(ProcessEntry.subtrees(of: [10], in: table) == [10, 11, 12])
        #expect(ProcessEntry.subtrees(of: [11, 20], in: table) == [11, 12, 20])
        #expect(ProcessEntry.subtrees(of: [30], in: table) == [30, 31])
        #expect(ProcessEntry.subtrees(of: [], in: table).isEmpty)
        #expect(ProcessEntry.subtrees(of: [99], in: table) == [99])
    }

    @Test func theFakeKeepsFullCommandLinesOnlyUnderTheRoots() {
        let fake = FakeProcessInspector(processes: [
            ProcessEntry(pid: 10, parentPID: 1, commandLine: "/opt/claude --resume"),
            ProcessEntry(pid: 11, parentPID: 10, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/s.sh"),
            ProcessEntry(pid: 20, parentPID: 1, commandLine: "/bin/zsh -c source ~/.claude/shell-snapshots/t.sh"),
        ])
        let listed = fake.listProcesses(argumentsUnder: [10])
        #expect(listed.map(\.pid) == [10, 11, 20])
        #expect(listed.map(\.parentPID) == [1, 10, 1])
        #expect(listed.map(\.commandLine) == [
            "/opt/claude --resume", "/bin/zsh -c source ~/.claude/shell-snapshots/s.sh", "zsh",
        ])
        #expect(fake.listProcesses(argumentsUnder: []).map(\.commandLine) == ["claude", "zsh", "zsh"])
    }

    @Test func memoryLog() {
        let log = MemoryEventLog()
        log.log("one")
        log.log("two")
        #expect(log.lines == ["one", "two"])
    }

    @Test func dryRunSwitch() {
        #expect(DryRun.isRequested(arguments: ["app", "--dry-run"], environment: [:]))
        #expect(DryRun.isRequested(arguments: ["app"], environment: ["LASTTRACK_DRY_RUN": "1"]))
        #expect(!DryRun.isRequested(arguments: ["app"], environment: ["LASTTRACK_DRY_RUN": "0"]))
        #expect(!DryRun.isRequested(arguments: ["--dry-run"], environment: [:]))
    }

    @Test func sleepDisabledMismatch() {
        #expect(SleepDisabledWrite(requested: true, actual: false, dryRun: false).isMismatch)
        #expect(!SleepDisabledWrite(requested: true, actual: false, dryRun: true).isMismatch)
    }
}

@Suite struct PathLayout {
    let paths = LastTrackPaths(home: URL(filePath: "/Users/me", directoryHint: .isDirectory))

    @Test func claudePaths() {
        #expect(paths.claudeSessions.path == "/Users/me/.claude/sessions")
        #expect(paths.claudeProjects.path == "/Users/me/.claude/projects")
        #expect(paths.sessionFile(pid: 11773).path == "/Users/me/.claude/sessions/11773.json")
    }

    @Test func projectFolderReplacesSlashesAndDots() {
        #expect(LastTrackPaths.projectFolderName(forCwd: "/Users/me/Code/my.app") == "-Users-me-Code-my-app")
        #expect(paths.projectFolder(forCwd: "/Users/me").path == "/Users/me/.claude/projects/-Users-me")
    }

    @Test func ownFiles() {
        #expect(paths.controlSocket.path == "/Users/me/Library/Application Support/LastTrack/control.sock")
        #expect(paths.logFile.path == "/Users/me/Library/Logs/LastTrack/lasttrack.log")
        #expect(paths.launchAgentPlist.path == "/Users/me/Library/LaunchAgents/dev.lasttrack.app.plist")
        #expect(paths.sleepDisabledOwnershipFlag.deletingLastPathComponent() == paths.applicationSupport)
        #expect(LastTrackPaths.sudoersFile.path == "/etc/sudoers.d/lasttrack")
    }

    @Test func claudeDirectoryOverride() {
        let custom = LastTrackPaths(home: paths.home, claudeDirectory: URL(filePath: "/tmp/cc", directoryHint: .isDirectory))
        #expect(custom.claudeSessions.path == "/tmp/cc/sessions")
    }

    @Test func aDryRunNamesEveryPerInstanceFileApart() {
        let dry = LastTrackPaths(home: paths.home, dryRun: true)
        let pairs = [
            (paths.controlSocket, dry.controlSocket), (paths.controlLock, dry.controlLock),
            (paths.sleepDisabledOwnershipFlag, dry.sleepDisabledOwnershipFlag),
            (paths.shutdownPendingMarker, dry.shutdownPendingMarker), (paths.logFile, dry.logFile),
        ]
        for (real, dryRun) in pairs { #expect(real != dryRun) }
        #expect(dry.controlSocket.lastPathComponent == "control-dry-run.sock")
        #expect(dry.controlLock.lastPathComponent == "control-dry-run.lock")
        #expect(paths.controlLock.lastPathComponent == "control.lock")
        // Same folder, so the installed app's log is neither appended to nor rotated by a dry run.
        #expect(dry.logFile.path == "/Users/me/Library/Logs/LastTrack/lasttrack-dry-run.log")
    }

    @Test func environmentOverridesApplyOnlyInDryRun() {
        let environment = ["LASTTRACK_CLAUDE_ROOT": "/private/tmp/fake-claude", "LASTTRACK_SUPPORT_DIR": "/private/tmp/lt-dry"]
        let dry = LastTrackPaths.current(dryRun: true, environment: environment)
        #expect(dry.claudeSessions.path == "/private/tmp/fake-claude/sessions")
        #expect(dry.controlSocket.path == "/private/tmp/lt-dry/control-dry-run.sock")
        #expect(dry.logFile.path == "/private/tmp/lt-dry/lasttrack-dry-run.log")
        #expect(dry.overriddenSettingsSuite == "/private/tmp/lt-dry/settings")
        #expect(LastTrackPaths.ignoredOverrides(dryRun: true, environment: environment).isEmpty)

        let real = LastTrackPaths.current(dryRun: false, environment: environment)
        #expect(real == LastTrackPaths.current)
        #expect(!real.claudeSessions.path.hasPrefix("/private/tmp"))
        #expect(!real.controlSocket.path.hasPrefix("/private/tmp"))
        #expect(real.overriddenSettingsSuite == nil)
        #expect(Set(LastTrackPaths.ignoredOverrides(dryRun: false, environment: environment)) == Set(environment.keys))

        // Relative or empty values are not overrides.
        let odd = LastTrackPaths.current(dryRun: true, environment: ["LASTTRACK_SUPPORT_DIR": "relative", "LASTTRACK_CLAUDE_ROOT": ""])
        #expect(odd.supportDirectoryOverride == nil)
        #expect(odd.claudeDirectory == LastTrackPaths.current.claudeDirectory)
    }
}

@Test func theAsleepTotalDoesNotGrowWhileTheMacIsAwake() async throws {
    let clock = SystemWallClock()
    let before = clock.asleepTotal()
    try await Task.sleep(for: .milliseconds(200))
    let after = clock.asleepTotal()
    #expect(before >= 0)
    #expect(after - before < 0.05, "awake time is not sleep")

    let manual = ManualWallClock(t0)
    manual.advance(by: 30)
    #expect(manual.asleepTotal() == 0)
    manual.sleep(for: 15)
    #expect(manual.asleepTotal() == 15)
    #expect(manual.now() == t0 + 45)
}
