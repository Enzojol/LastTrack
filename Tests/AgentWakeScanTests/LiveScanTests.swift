import AgentWakeCore
@testable import AgentWakeScan
import Foundation
import Testing

/// Scans the real `~/.claude` of this Mac with the production process inspector and prints the
/// structure it found (names, labels, start times, counts; never transcript contents) plus the
/// cost of one scan. Opt-in: `AGENTWAKE_LIVE_SCAN=1 swift test --filter LiveScan`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AGENTWAKE_LIVE_SCAN"] == "1"))
func liveScanOfThisMac() {
    let inspector = SystemProcessInspector()
    let scanner = SessionScanner(paths: .current, processes: inspector)
    let iso = Date.ISO8601FormatStyle()

    let clock = ContinuousClock()
    var snapshot = Snapshot.empty(at: Date())
    let cold = clock.measure { snapshot = scanner.scan() }
    let coldBytes = scanner.lastStatistics.bytesRead
    var warm: [Duration] = []
    for _ in 0..<20 { warm.append(clock.measure { snapshot = scanner.scan() }) }
    let warmBytes = scanner.lastStatistics.bytesRead
    let roots = Set(snapshot.sessions.map(\.pid))
    let processes = clock.measure { _ = inspector.listProcesses(argumentsUnder: roots) }

    print("live: cold scan \(cold), read \(coldBytes) bytes")
    print("live: warm scan median \(warm.sorted()[warm.count / 2]), max \(warm.max()!), last read \(warmBytes) bytes")
    print("live: listProcesses alone \(processes)")
    for session in snapshot.sessions {
        print("live: session pid=\(session.pid) id=\(session.id) status=\(session.status.rawValue) " +
              "name=\"\(session.name)\" since=\(session.since.formatted(iso)) shells=\(session.backgroundShellCount) " +
              "children=\(session.children.count) working=\(session.isWorking)")
        for child in session.children {
            print("live:   \(child.kind.rawValue) \(child.id) \"\(child.name)\" phase=\(child.phase ?? "-") " +
                  "since=\(child.since.formatted(iso))")
        }
    }
    print("live: agentCount=\(snapshot.agentCount) working=\(snapshot.summary.workingCount) waiting=\(snapshot.summary.waiting.count)")
    #expect(!snapshot.sessions.isEmpty)
}
