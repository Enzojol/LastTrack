import LastTrackCore
@testable import LastTrackScan
import Darwin
import Foundation
import Testing

/// Codex folders beside `~/.codex`: the app's own `CODEX_HOME` and the `CODEX_HOME` of live
/// Codex processes.
@Suite struct CodexRootsTests {
    static let idMain = "c0de0000-0000-4000-8000-000000000001"
    static let idWork = "c0de0000-0000-4000-8000-000000000002"
    static let idOther = "c0de0000-0000-4000-8000-000000000003"
    static let started = FixtureHome.now.addingTimeInterval(-3600)

    let codex: CodexHome
    let processes: ProviderProcesses

    init() throws {
        codex = try CodexHome.make()
        processes = ProviderProcesses(FakeProcessInspector())
    }

    var root: String { codex.home.root.path(percentEncoded: false).trimmingSuffix("/") }

    static func file(_ id: String) -> String { CodexHome.day + Rollout.fileName(id) }

    /// A rollout with an open turn, written under `folder` (a path relative to `.codex`).
    func rollout(_ id: String, in folder: String = "") throws -> String {
        let relative = folder + Self.file(id)
        try codex.write(relative, [Rollout.meta(id: id, cwd: "/w/\(id.suffix(1))"), Rollout.started("t1")])
        return (codex.path(relative) as NSString).standardizingPath
    }

    func inspector(
        _ table: [(pid: Int32, name: String)], environment: [Int32: String] = [:], held: [Int32: String] = [:],
        arguments: [Int32: [String]] = [:], parents: [Int32: Int32] = [:]
    ) -> FakeProcessInspector {
        var inspector = FakeProcessInspector(
            alive: Set(table.map(\.pid)),
            processes: table.map { ProcessEntry(pid: $0.pid, parentPID: parents[$0.pid] ?? 1, commandLine: $0.name) },
            cpu: Dictionary(uniqueKeysWithValues: table.map { ($0.pid, 1) }),
            argv: arguments,
            environment: environment.mapValues { [LastTrackPaths.codexHomeKey: $0] },
            startTimes: Dictionary(uniqueKeysWithValues: table.map { ($0.pid, Self.started) }))
        inspector.openFilePaths = held.mapValues { [$0] }
        return inspector
    }

    func provider(paths: LastTrackPaths? = nil) -> CodexRolloutProvider {
        CodexRolloutProvider(paths: paths ?? codex.paths, table: ProcessTableSource(processes: processes))
    }

    func scan(_ provider: CodexRolloutProvider, claimed: Set<Int32> = []) -> AgentProviderResult {
        provider.scan(AgentScanContext(now: FixtureHome.now, settings: ScanSettings(), claimedPIDs: claimed))
    }

    // MARK: A process names a folder

    @Test func aFolderNamedByACodexProcessIsScanned() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idWork, in: "../.codex-work/")
        processes.set(inspector([(70, "codex")], environment: [70: "~/.codex-work"], held: [70: path]))
        let provider = provider()
        let result = scan(provider)
        #expect(result.sessions.map(\.id) == [Self.idWork])
        #expect(result.sessions.first?.pid == 70 && result.claimedPIDs == [70])
        #expect(provider.lastRoots == [root + "/.codex", root + "/.codex-work"])
    }

    @Test func aFolderNamedByACodexProcessIsFoundWithoutHeldFilesToo() throws {
        defer { codex.remove() }
        _ = try rollout(Self.idWork, in: "../.codex-work/")
        processes.set(inspector([(70, "codex")], environment: [70: root + "/.codex-work"]))
        #expect(scan(provider()).sessions.map(\.id) == [Self.idWork], "files of the folder, by modification time")
    }

    @Test func twoProcessesWithOneFolderScanItOnce() throws {
        defer { codex.remove() }
        let first = try rollout(Self.idWork, in: "../.codex-work/")
        let second = try rollout(Self.idOther, in: "../.codex-work/")
        // The same folder written two ways, and through a link.
        try FileManager.default.createSymbolicLink(
            atPath: root + "/codex-link", withDestinationPath: root + "/.codex-work")
        processes.set(inspector(
            [(70, "codex"), (80, "codex"), (90, "codex")],
            environment: [70: "~/.codex-work", 80: root + "/.codex-work/", 90: root + "/codex-link"],
            held: [70: first, 80: second]))
        let provider = provider()
        let result = scan(provider)
        #expect(Set(result.sessions.map(\.id)) == [Self.idWork, Self.idOther])
        #expect(provider.lastRoots == [root + "/.codex", root + "/.codex-work"])
    }

    @Test func theDefaultFolderIsNotScannedTwiceWhenAProcessNamesIt() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idMain)
        processes.set(inspector([(70, "codex")], environment: [70: "~/.codex"], held: [70: path]))
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.idMain])
        #expect(provider.lastRoots == [root + "/.codex"])
    }

    @Test func aFolderInAGuardedPlaceOrOutsideTheHomeIsNeverRead() throws {
        defer { codex.remove() }
        let documents = try rollout(Self.idWork, in: "../Documents/codex/")
        let main = try rollout(Self.idMain)
        let volume = "/Volumes/External/codex"
        processes.set(inspector(
            [(70, "codex"), (80, "codex"), (90, "codex")],
            environment: [70: "~/Documents/codex", 80: volume], held: [70: documents, 80: volume + "/x", 90: main]))
        let provider = provider()
        let result = scan(provider)
        #expect(result.sessions.map(\.id) == [Self.idMain], "only the default folder's file")
        #expect(result.claimedPIDs == [90], "the others are left to the process-only watcher")
        #expect(provider.lastRoots == [root + "/.codex"])
        #expect(!provider.lastStatistics.opened.contains(documents))
        #expect(result.skippedCodexRoots == [root + "/Documents/codex", volume], "named for doctor")
    }

    @Test func aProcessWhoseFolderIsRefusedIsNeverGivenAnotherFoldersFile() throws {
        defer { codex.remove() }
        let main = try rollout(Self.idMain)
        _ = try rollout(Self.idWork, in: "../Documents/codex/")
        // Its open files cannot be listed: a fresh file of ~/.codex is not matched to it by time.
        processes.set(inspector([(70, "codex")], environment: [70: "~/Documents/codex"]))
        #expect(scan(provider()).sessions.isEmpty)

        // Nor is a ~/.codex file it would hold.
        processes.set(inspector([(80, "codex")], environment: [80: "~/Documents/codex"], held: [80: main]))
        let held = scan(provider())
        #expect(held.sessions.isEmpty && held.claimedPIDs.isEmpty, "left to the process-only watcher")
    }

    @Test func aProcessPastTheFolderLimitIsNeverGivenAnotherFoldersFile() throws {
        defer { codex.remove() }
        _ = try rollout(Self.idMain)
        let table = (1...8).map { (pid: Int32(100 + $0), name: "codex") }
        let environment = Dictionary(uniqueKeysWithValues: table.map { ($0.pid, "~/codex\($0.pid)") })
        let held = Dictionary(uniqueKeysWithValues: table.dropLast().map { ($0.pid, "/elsewhere/x") })
        // 101 to 107 fill the limit with ~/.codex; 108's folder is not scanned and its files cannot
        // be listed: the ~/.codex file is not its own.
        processes.set(inspector(table, environment: environment, held: held))
        let provider = provider()
        let result = scan(provider)
        #expect(provider.lastRoots.count == Tunables.maxClaudeRoots)
        #expect(!provider.lastRoots.contains(root + "/codex108"))
        #expect(result.sessions.isEmpty)
    }

    @Test func aLinkIntoAGuardedPlaceIsGuardedToo() throws {
        defer { codex.remove() }
        let documents = try rollout(Self.idWork, in: "../Documents/codex/")
        try FileManager.default.createSymbolicLink(atPath: root + "/codex-link", withDestinationPath: root + "/Documents/codex")
        processes.set(inspector([(70, "codex")], environment: [70: "~/codex-link"], held: [70: documents]))
        let provider = provider()
        var expected = AgentProviderResult.empty
        expected.skippedCodexRoots = [root + "/codex-link"]
        #expect(scan(provider) == expected)
        #expect(provider.lastRoots == [root + "/.codex"])
    }

    @Test func withNoFolderNamedOnlyTheDefaultOneIsScanned() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idMain)
        processes.set(inspector([(70, "codex")], held: [70: path]))
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.idMain])
        #expect(provider.lastRoots == [root + "/.codex"])
    }

    @Test func aRelativeOrEmptyFolderIsIgnored() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idMain)
        processes.set(inspector(
            [(70, "codex"), (80, "codex")], environment: [70: "relative/codex", 80: "  "], held: [70: path]))
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.idMain])
        #expect(provider.lastRoots == [root + "/.codex"])
    }

    @Test func atMostEightFoldersAreScanned() throws {
        defer { codex.remove() }
        let table = (1...10).map { (pid: Int32(100 + $0), name: "codex") }
        let environment = Dictionary(uniqueKeysWithValues: table.map { ($0.pid, "~/codex\($0.pid)") })
        processes.set(inspector(table, environment: environment))
        let provider = provider()
        _ = scan(provider)
        #expect(provider.lastRoots.count == Tunables.maxClaudeRoots)
        #expect(provider.lastRoots.first == root + "/.codex")
    }

    // MARK: Which process counts as Codex

    @Test func aCodexRunByNodeIsRecognizedByItsPackage() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idWork, in: "../.codex-work/")
        // The launcher carries the variable; the native binary below it holds the file.
        processes.set(inspector(
            [(69, "node"), (70, "codex")], environment: [69: "~/.codex-work"], held: [70: path],
            arguments: [69: ["node", "/usr/local/lib/node_modules/@openai/codex/bin/codex.js"]], parents: [70: 69]))
        let provider = provider()
        #expect(scan(provider).sessions.map(\.id) == [Self.idWork])
        #expect(provider.lastRoots == [root + "/.codex", root + "/.codex-work"])
    }

    @Test func aScriptThatIsNotCodexIsNotAskedForItsEnvironment() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idMain)
        processes.set(inspector(
            [(60, "node"), (70, "codex")], environment: [60: "~/.codex-work"], held: [70: path],
            arguments: [60: ["node", "/x/node_modules/typescript/bin/tsc"]]))
        _ = scan(provider())
        #expect(processes.environmentReads == [70])
    }

    @Test func theEnvironmentIsReadOncePerProcessAndOnlyForUnclaimedOnes() throws {
        defer { codex.remove() }
        let path = try rollout(Self.idMain)
        processes.set(inspector([(70, "codex"), (80, "codex")], held: [70: path]))
        let provider = provider()
        _ = scan(provider)
        _ = scan(provider)
        #expect(processes.environmentReads.sorted() == [70, 80], "once each, not once per pass")

        let claimed = ProviderProcesses(inspector([(70, "codex"), (80, "codex")], held: [70: path]))
        let other = CodexRolloutProvider(paths: codex.paths, table: ProcessTableSource(processes: claimed))
        _ = scan(other, claimed: [80])
        #expect(claimed.environmentReads == [70], "80 belongs to an earlier provider")
    }

    @Test func noCodexProcessMeansNothingIsRead() throws {
        defer { codex.remove() }
        _ = try rollout(Self.idMain)
        processes.set(inspector([(60, "zsh")]))
        let provider = provider()
        #expect(scan(provider) == .empty)
        #expect(provider.lastRoots.isEmpty && provider.lastStatistics.opened.isEmpty)
        #expect(processes.environmentReads.isEmpty)
    }

    @Test func aProcessWithAFolderOfItsOwnIsNotGivenAnotherFoldersFile() throws {
        defer { codex.remove() }
        _ = try rollout(Self.idMain)
        _ = try rollout(Self.idWork, in: "../.codex-work/")
        // Open files cannot be listed (a missing entry reads as unknown): the files of the folders
        // are matched by time, but each process only to the folder it names.
        processes.set(inspector([(70, "codex"), (80, "codex")], environment: [80: "~/.codex-work"]))
        let owners = Dictionary(uniqueKeysWithValues: scan(provider()).sessions.map { ($0.id, $0.pid) })
        #expect(owners[Self.idWork] == 80)
        #expect(owners[Self.idMain] != 80)
    }

    // MARK: The app's own environment

    @Test func theAppsOwnCodexHomeIsScannedBesideTheDefaultFolder() throws {
        defer { codex.remove() }
        let main = try rollout(Self.idMain)
        let work = try rollout(Self.idWork, in: "../.codex-work/")
        var paths = codex.paths
        paths.codexEnvironmentDirectory = codex.home.root.appending(path: ".codex-work", directoryHint: .isDirectory)
        processes.set(inspector([(70, "codex"), (80, "codex")], held: [70: main, 80: work]))
        let provider = provider(paths: paths)
        #expect(Set(scan(provider).sessions.map(\.id)) == [Self.idMain, Self.idWork])
        #expect(provider.lastRoots == [root + "/.codex", root + "/.codex-work"])
    }
}

@Suite struct CodexPathsTests {
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)

    @Test func theCodexHomeOfTheEnvironmentIsKeptBesideTheDefaultFolder() {
        let paths = LastTrackPaths.current(dryRun: false, environment: ["CODEX_HOME": "/Users/x/.codex-work"])
        #expect(paths.codexDirectory == home.appending(path: ".codex", directoryHint: .isDirectory))
        #expect(paths.codexEnvironmentDirectory?.path(percentEncoded: false) == "/Users/x/.codex-work/")
        #expect(LastTrackPaths.current(dryRun: false, environment: [:]).codexEnvironmentDirectory == nil)
        #expect(LastTrackPaths.current(dryRun: false, environment: ["CODEX_HOME": "relative"]).codexEnvironmentDirectory == nil)
    }

    @Test func aDryRunPointedAtAnotherCodexFolderReplacesBoth() {
        let environment = ["CODEX_HOME": "/Users/x/.codex-work", "LASTTRACK_CODEX_ROOT": "/tmp/fake-codex"]
        let paths = LastTrackPaths.current(dryRun: true, environment: environment)
        #expect(paths.codexDirectory.path(percentEncoded: false) == "/tmp/fake-codex/")
        #expect(paths.codexEnvironmentDirectory == nil)

        let plain = LastTrackPaths.current(dryRun: true, environment: ["CODEX_HOME": "/Users/x/.codex-work"])
        #expect(plain.codexDirectory == home.appending(path: ".codex", directoryHint: .isDirectory))
        #expect(plain.codexEnvironmentDirectory?.path(percentEncoded: false) == "/Users/x/.codex-work/")
    }
}
