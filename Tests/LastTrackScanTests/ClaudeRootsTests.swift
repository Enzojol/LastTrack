import LastTrackCore
@testable import LastTrackScan
import Darwin
import Foundation
import Testing

/// F7: Claude Code folders beside `~/.claude`, from the settings and from `CLAUDE_CONFIG_DIR`.
@Suite struct ClaudeRootsTests {
    let home: FixtureHome
    let processes: ProviderProcesses
    let clock = ManualWallClock(FixtureHome.now)

    init() throws {
        home = try FixtureHome.empty()
        // 100: a session in ~/.claude. 200: a session in ~/.claude-work, started with
        // CLAUDE_CONFIG_DIR. 300: a Claude whose folder holds no session file.
        processes = ProviderProcesses(FakeProcessInspector(
            alive: [100, 200, 300],
            processes: [
                ProcessEntry(pid: 100, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 200, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 300, parentPID: 1, commandLine: "claude"),
            ],
            cpu: [100: 1, 200: 1, 300: 1],
            environment: [200: [ClaudeRootsProvider.configDirectoryKey: "~/.claude-work"],
                          300: [ClaudeRootsProvider.configDirectoryKey: home.root.path(percentEncoded: false) + "cfg/empty"]]))
        try home.write("sessions/100.json", Self.session(pid: 100, id: "d0000000-0000-4000-8000-000000000100", cwd: "/w/main"))
        try write("../.claude-work/sessions/200.json", Self.session(pid: 200, id: "d0000000-0000-4000-8000-000000000200", cwd: "/w/work"))
    }

    static func session(pid: Int32, id: String, cwd: String, status: String = "busy") -> String {
        #"{"pid":\#(pid),"sessionId":"\#(id)","cwd":"\#(cwd)","status":"\#(status)","statusUpdatedAt":1796525000000}"#
    }

    func write(_ relative: String, _ text: String) throws { try home.write(relative, text) }

    var root: String { home.root.path(percentEncoded: false).trimmingSuffix("/") }

    func compose(_ settings: ScanSettings = ScanSettings()) -> Snapshot {
        AgentScan(paths: home.paths, processes: processes, clock: clock).scan(settings)
    }

    @Test func aFolderNamedByAClaudeProcessIsScannedAndRowsCarryTheirProfile() throws {
        defer { home.remove() }
        let snapshot = compose()
        #expect(snapshot.sessions.map(\.pid).sorted() == [100, 200, 300])
        let main = try #require(snapshot.session(pid: 100))
        let work = try #require(snapshot.session(pid: 200))
        #expect(main.profile == ".claude" && work.profile == ".claude-work")
        #expect(work.source == .sessionFile && work.kind == .claudeCode && work.status == .busy)
        #expect(snapshot.claudeRoots == [root + "/.claude", root + "/.claude-work", root + "/cfg/empty"])
        #expect(snapshot.showsProfiles)

        let orphan = try #require(snapshot.session(pid: 300))
        #expect(orphan.source == .process && orphan.name == "claude" && orphan.profile == nil, "no session file anywhere")
    }

    @Test func theEnvironmentIsReadOncePerProcessAndOnlyForUnclaimedClaudes() {
        defer { home.remove() }
        let scan = AgentScan(paths: home.paths, processes: processes, clock: clock)
        _ = scan.scan(ScanSettings())
        clock.advance(by: 2)
        _ = scan.scan(ScanSettings())
        #expect(processes.environmentReads.sorted() == [200, 300], "100 is the default folder's own session")
    }

    @Test func foldersFromTheSettingsComeFirstWithoutDuplicates() {
        defer { home.remove() }
        let settings = ScanSettings(extraClaudeRoots: ["~/.claude-alt/", "~/.claude", root + "/.claude-work", "relative/path", "~/.claude-alt"])
        let snapshot = compose(settings)
        #expect(snapshot.claudeRoots == [root + "/.claude", root + "/.claude-alt", root + "/.claude-work", root + "/cfg/empty"])
    }

    @Test func atMostEightFoldersAreScanned() {
        defer { home.remove() }
        let settings = ScanSettings(extraClaudeRoots: (1...9).map { "~/profile\($0)" })
        let snapshot = compose(settings)
        #expect(snapshot.claudeRoots.count == Tunables.maxClaudeRoots)
        #expect(snapshot.claudeRoots.last == root + "/profile7")
        // Beyond the cap the work session is not read from its folder, but its process is still a row.
        let work = snapshot.session(pid: 200)
        #expect(work?.source == .process)
    }

    @Test func oneFolderShowsNoProfiles() throws {
        defer { home.remove() }
        processes.update { $0.environment = [:] }
        let snapshot = compose()
        #expect(snapshot.claudeRoots == [root + "/.claude"])
        #expect(!snapshot.showsProfiles)
    }

    @Test func anUnknownFileInAnExtraFolderIsUncertainAndSoIsAFolderItMayNotRead() throws {
        defer {
            chmod(home.path("../.claude-work/sessions"), 0o755)
            home.remove()
        }
        try write("../.claude-work/sessions/200.json", #"{"pid":200,"format":"next"}"#)
        let unknown = compose()
        #expect(unknown.unrecognizedSessionCount == 1)
        #expect(unknown.session(pid: 200) == nil, "an unknown file's process is not a second row")

        // No permission (as after a refused macOS privacy prompt): one uncertain agent for that
        // folder, which holds the end action off, not a blind scan of everything.
        chmod(home.path("../.claude-work/sessions"), 0)
        let refused = compose()
        #expect(!refused.scanFailed)
        #expect(refused.unrecognizedSessionCount == 1)
        #expect(refused.session(pid: 100) != nil)
    }

    @Test func aFolderInAGuardedPlaceOrOutsideTheHomeIsNotReadUnlessTheOwnerAddedIt() throws {
        defer { home.remove() }
        let documents = root + "/Documents/claude-work"
        try write("../Documents/claude-work/sessions/200.json", Self.session(pid: 200, id: "d0000000-0000-4000-8000-000000000200", cwd: "/w/work"))
        processes.update {
            $0.environment = [200: [ClaudeRootsProvider.configDirectoryKey: "~/Documents/claude-work"],
                              300: [ClaudeRootsProvider.configDirectoryKey: "/Volumes/External/claude"]]
        }
        let snapshot = compose()
        #expect(snapshot.claudeRoots == [root + "/.claude"])
        #expect(snapshot.skippedClaudeRoots == [documents, "/Volumes/External/claude"])
        #expect(snapshot.session(pid: 200)?.source == .process, "watched by its process instead")
        #expect(!snapshot.scanFailed && snapshot.unrecognizedSessionCount == 0)

        // Added by the owner in Settings: read.
        let chosen = compose(ScanSettings(extraClaudeRoots: ["~/Documents/claude-work"]))
        #expect(chosen.claudeRoots == [root + "/.claude", documents])
        #expect(chosen.session(pid: 200)?.source == .sessionFile)
        #expect(chosen.skippedClaudeRoots == ["/Volumes/External/claude"])
    }

    @Test func theGuardedPlacesAreTheOnesMacOSPromptsFor() {
        let home = "/Users/someone"
        for guarded in ["/Users/someone/Documents/x", "/Users/someone/Desktop", "/Users/someone/Downloads/a/b",
                        "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/c",
                        "/Users/someone/Library/CloudStorage/Dropbox/c", "/Users/someone/Library/Containers/app/c",
                        "/Users/someone/Library/Group Containers/g/c", "/Volumes/External/c", "/tmp/c", "/Users/other/.claude"] {
            #expect(ProtectedFolders.isGuarded(guarded, home: home), "\(guarded)")
        }
        for open in ["/Users/someone/.claude-work", "/Users/someone/Code/DocumentsTool/.claude", "/Users/someone/Library/Application Support/x"] {
            #expect(!ProtectedFolders.isGuarded(open, home: home), "\(open)")
        }
    }

    @Test func anUnknownFileInTheDefaultFolderIsNotAProcessRowEither() throws {
        defer { home.remove() }
        try write("sessions/100.json", #"{"pid":100,"format":"next"}"#)
        let snapshot = compose()
        #expect(snapshot.unrecognizedSessionCount == 1)
        #expect(snapshot.session(pid: 100) == nil)
    }

    @Test func aClaudeInstalledThroughNpmNamesItsFolderToo() throws {
        defer { home.remove() }
        try write("../.claude-npm/sessions/400.json", Self.session(pid: 400, id: "d0000000-0000-4000-8000-000000000400", cwd: "/w/npm"))
        let npm = home.root.path(percentEncoded: false) + ".claude-npm"
        processes.update {
            $0.alive.insert(400)
            $0.claude.insert(400)
            $0.alive.insert(500)
            $0.processes += [
                ProcessEntry(pid: 400, parentPID: 1, commandLine: "node"),
                ProcessEntry(pid: 500, parentPID: 1, commandLine: "node"),
            ]
            $0.cpu[400] = 1
            $0.cpu[500] = 1
            $0.argv[400] = ["node", "/usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js"]
            $0.argv[500] = ["node", "/x/node_modules/typescript/bin/tsc"]
            $0.environment[400] = [ClaudeRootsProvider.configDirectoryKey: npm]
            $0.environment[500] = [ClaudeRootsProvider.configDirectoryKey: root + "/.claude-other"]
        }
        let scan = AgentScan(paths: home.paths, processes: processes, clock: clock)
        let snapshot = scan.scan(ScanSettings())
        let session = try #require(snapshot.session(pid: 400))
        #expect(session.source == .sessionFile && session.profile == ".claude-npm" && session.kind == .claudeCode)
        #expect(snapshot.claudeRoots == [root + "/.claude", root + "/.claude-work", root + "/cfg/empty", root + "/.claude-npm"])
        #expect(!processes.environmentReads.contains(500), "a script that is not Claude Code is not asked")

        // Once per process and name list: the argv of a script host is read one time for every provider.
        clock.advance(by: 2)
        _ = scan.scan(ScanSettings())
        #expect(processes.argumentReads.filter { $0 == 400 }.count == 1)
        #expect(processes.environmentReads.filter { $0 == 400 }.count == 1)
    }

    @Test func aDryRunOnAnotherFolderLeavesTheRealFoldersClaudesAlone() throws {
        defer { home.remove() }
        // The dry run scans `dry/` instead of `~/.claude`: 100 (no variable) and a Claude naming
        // `~/.claude` explicitly use the folder it replaces; 200 and 300 name folders of their own.
        let dry = home.root.appending(path: "dry", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dry.appending(path: "sessions"), withIntermediateDirectories: true)
        let table = ProviderProcesses(FakeProcessInspector(
            alive: [100, 101, 200, 300, 400],
            processes: [
                ProcessEntry(pid: 100, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 101, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 200, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 300, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 400, parentPID: 100, commandLine: "gemini"),
            ],
            cpu: [100: 1, 101: 1, 200: 1, 300: 1, 400: 1],
            environment: [101: [ClaudeRootsProvider.configDirectoryKey: "~/.claude/"],
                          200: [ClaudeRootsProvider.configDirectoryKey: "~/.claude-work"],
                          300: [ClaudeRootsProvider.configDirectoryKey: home.root.path(percentEncoded: false) + "cfg/empty"]]))
        let paths = LastTrackPaths(home: home.root, claudeDirectory: dry, dryRun: true)
        let snapshot = AgentScan(paths: paths, processes: table, clock: clock).scan(ScanSettings())

        #expect(snapshot.sessions.map(\.pid).sorted() == [200, 300])
        #expect(!snapshot.claudeRoots.contains(root + "/.claude"))

        // The same table in real mode: 100 is ~/.claude's own session.
        let real = AgentScan(paths: home.paths, processes: table, clock: clock).scan(ScanSettings())
        #expect(real.session(pid: 100)?.source == .sessionFile)
    }
}

/// The whole composition with every provider, against one fake process table.
@Test func everyToolAppearsOnceWithItsOwnReader() throws {
    let codex = try CodexHome.make()
    defer { codex.remove() }
    let home = codex.home
    let codexID = "c0de0000-0000-4000-8000-0000000000aa"
    try home.write("sessions/100.json", #"{"pid":100,"sessionId":"e0000000-0000-4000-8000-000000000100","cwd":"/w/main","status":"busy"}"#)
    try codex.write(CodexHome.day + Rollout.fileName(codexID), [Rollout.meta(id: codexID, cwd: "/w/cx"), Rollout.started("t1")])
    let processes = FakeProcessInspector(
        alive: [100, 101, 102, 200, 300],
        claude: [100],
        processes: [
            ProcessEntry(pid: 100, parentPID: 1, commandLine: "claude"),
            // The Claude session's Bash tool ran gemini: that is the session's work, not a row.
            ProcessEntry(pid: 101, parentPID: 100, commandLine: "zsh"),
            ProcessEntry(pid: 102, parentPID: 101, commandLine: "gemini"),
            ProcessEntry(pid: 200, parentPID: 1, commandLine: "codex"),
            ProcessEntry(pid: 300, parentPID: 1, commandLine: "goose"),
        ],
        cpu: [100: 1, 102: 1, 200: 1, 300: 1],
        startTimes: [200: FixtureHome.now.addingTimeInterval(-3600)])
    let snapshot = AgentScan(paths: codex.paths, processes: processes, clock: ManualWallClock(FixtureHome.now)).scan(ScanSettings())
    let rows = snapshot.sessions.map { "\($0.kind.rawValue):\($0.source.rawValue):\($0.pid)" }.sorted()
    #expect(rows == ["claudeCode:sessionFile:100", "codex:rollout:200", "other:process:300"])
    #expect(snapshot.showsToolBadges)
    #expect(snapshot.summary.workingCount == 3)
    #expect(Set(snapshot.sessions.map(\.id)).count == 3)
}

/// The app's wiring shares the scanner's process table when the composer is given the scan's time.
@Test func theProvidersReuseTheScannersProcessTable() throws {
    let home = try FixtureHome.empty()
    defer { home.remove() }
    try home.write("sessions/100.json", #"{"pid":100,"sessionId":"s","cwd":"/w","status":"busy"}"#)
    let counting = CountingTable(FakeProcessInspector(
        alive: [100], processes: [ProcessEntry(pid: 100, parentPID: 1, commandLine: "claude")]))
    let scan = AgentScan(paths: home.paths, processes: counting, clock: ManualWallClock(FixtureHome.now))
    _ = scan.scan(ScanSettings())
    #expect(counting.listings == 1)
}

private final class CountingTable: ProcessInspecting {
    let inner: FakeProcessInspector
    private let count = Locked(0)
    init(_ inner: FakeProcessInspector) { self.inner = inner }
    var listings: Int { count.withLock { $0 } }
    func isAlive(pid: Int32) -> Bool { inner.isAlive(pid: pid) }
    func isClaude(pid: Int32, procStart: String?) -> Bool { inner.isClaude(pid: pid, procStart: procStart) }
    func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        count.withLock { $0 += 1 }
        return inner.listProcesses(argumentsUnder: roots)
    }
    func isStopped(pid: Int32) -> Bool { inner.isStopped(pid: pid) }
    func cpuTime(pid: Int32) -> TimeInterval? { inner.cpuTime(pid: pid) }
}

// MARK: Owner lookup (F8)

@Test func theOwnerIsTheNearestRegularApplicationUpTheTree() {
    let parents: [Int32: Int32] = [900: 800, 800: 700, 700: 600, 600: 1]
    let parent = { (pid: Int32) in parents[pid] }
    #expect(ProcessAncestry.ancestors(of: 900, parent: parent) == [800, 700, 600])
    #expect(ProcessAncestry.owner(of: 900, parent: parent) { $0 == 600 || $0 == 700 } == 700)
    #expect(ProcessAncestry.owner(of: 900, parent: parent) { _ in false } == nil, "nothing to bring forward (tmux, launchd)")
    #expect(ProcessAncestry.owner(of: 900, parent: parent) { $0 == 900 } == 900)
    let cycle: [Int32: Int32] = [5: 6, 6: 5]
    #expect(ProcessAncestry.ancestors(of: 5) { cycle[$0] } == [6], "a stale reading cannot loop")
}
