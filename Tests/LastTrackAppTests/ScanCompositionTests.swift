import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@testable import LastTrackApp

/// A provider that answers what it is given and remembers what it was told.
private final class EchoProvider: AgentProviding {
    let result: AgentProviderResult
    private let told = Locked<[AgentScanContext]>([])

    init(_ result: AgentProviderResult) { self.result = result }

    var contexts: [AgentScanContext] { told.withLock { $0 } }

    func scan(_ context: AgentScanContext) -> AgentProviderResult {
        told.withLock { $0.append(context) }
        return result
    }
}

private func dependencies(scan: Snapshot, providers: [any AgentProviding]) -> AppDependencies {
    let log = MemoryEventLog()
    let power = DryRunPowerController(log: log, privilege: .installed)
    return AppDependencies(
        paths: LastTrackPaths(home: FileManager.default.temporaryDirectory, dryRun: true),
        scan: { scan }, power: power, shutdown: DryRunShutdownExecutor(power: power, log: log),
        log: log, clock: ManualWallClock(scan.takenAt), dryRun: true, settingsSuite: nil, writesLaunchAgent: false,
        agentProviders: providers)
}

@Test func theTickMergesTheProvidersIntoTheClaudeCodeScan() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let claude = AgentSession(id: "c", pid: 10, name: "main", status: .busy, since: now, cwd: "/w")
    let codex = AgentSession(
        id: "x", pid: 20, name: "proj", status: .busy, since: now, cwd: "/w/proj", kind: .codex, source: .rollout)
    let provider = EchoProvider(AgentProviderResult(sessions: [codex], claimedPIDs: [20]))
    let settings = ScanSettings(extraClaudeRoots: ["~/.claude-work"], customAgentNames: ["my-agent"])

    let snapshot = AppStore.composedScan(
        dependencies(scan: Snapshot(takenAt: now, sessions: [claude]), providers: [provider]), settings: settings)

    #expect(snapshot.sessions.map(\.id) == ["c", "x"])
    #expect(snapshot.showsToolBadges)
    let context = try #require(provider.contexts.first)
    #expect(context.now == now, "the scan's own time, so the providers reuse its process table")
    #expect(context.settings == settings)
    #expect(context.claimedPIDs == [10])
}

@Test func withoutProvidersTheTickKeepsTheScanAsItIs() {
    let snapshot = Snapshot(takenAt: Date(timeIntervalSince1970: 1_800_000_000), sessions: [])
    #expect(AppStore.composedScan(dependencies(scan: snapshot, providers: []), settings: ScanSettings()) == snapshot)
}
