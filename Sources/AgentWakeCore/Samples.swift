import Foundation

/// Sample data for previews, `--render-preview` and tests. Times are relative to `now` so
/// ticking views show sensible elapsed values.
extension Snapshot {
    /// A busy night: one session running a workflow of nine agents, a second session with one
    /// subagent and a background shell, and one session waiting for an answer.
    public static func sampleBusyNight(now: Date = Date()) -> Snapshot {
        let labels: [(String, String, TimeInterval)] = [
            ("build:scan", "Build", 61 * 60),
            ("build:policy", "Build", 58 * 60),
            ("build:power", "Build", 57 * 60),
            ("build:control", "Build", 55 * 60),
            ("build:ui", "Build", 52 * 60),
            ("build:app", "Build", 40 * 60),
            ("verify:scan", "Verify", 12 * 60),
            ("verify:policy", "Verify", 9 * 60),
            ("audit:contracts", "Audit", 45),
        ]
        let workflow = labels.enumerated().map { index, item in
            AgentChild(
                id: String(format: "a%016x", index + 1), name: item.0, kind: .workflow, phase: item.1,
                since: now - item.2)
        }
        return Snapshot(takenAt: now, sessions: [
            AgentSession(
                id: "5b0c6f1e-0000-4000-8000-000000000001", pid: 11773, name: "Application AgentWake pour Mac",
                status: .busy, since: now - (64 * 60 + 12), cwd: "/Users/me/Code/AgentWake",
                entrypoint: "cli", children: workflow),
            AgentSession(
                id: "5b0c6f1e-0000-4000-8000-000000000002", pid: 3220, name: "Refonte du portfolio",
                status: .busy, since: now - 12 * 60, cwd: "/Users/me/Code/Portfolio", entrypoint: "cli",
                backgroundShellCount: 1,
                children: [
                    AgentChild(id: "b000000000000001", name: "audit des liens", kind: .agent, since: now - 4 * 60)
                ]),
            AgentSession(
                id: "5b0c6f1e-0000-4000-8000-000000000003", pid: 4410, name: "Gym tracker",
                status: .waiting, since: now - 3 * 60, cwd: "/Users/me/Code/Gym tracker",
                waitingFor: "input needed", entrypoint: "cli"),
        ])
    }
}

extension PopoverState {
    public static func sampleBusyNight(now: Date = Date()) -> PopoverState {
        PopoverState(
            snapshot: .sampleBusyNight(now: now),
            policy: PolicyState(
                lidAwake: .holding,
                shutdown: .armed(grace: 120, workSeen: true, idleSince: nil),
                sleepDisabledRequested: true, idleAssertionHeld: true, lastWorkAt: now),
            settings: Settings(lidAwake: true),
            power: PowerReadings(onBattery: false, batteryPercent: 82, thermal: .nominal, lidClosed: false, sleepDisabled: true),
            now: now, launchAtLogin: true, dryRun: false)
    }

    public static func sampleEmpty(now: Date = Date()) -> PopoverState {
        PopoverState(
            snapshot: .empty(at: now), policy: .initial, settings: .defaults,
            power: PowerReadings(onBattery: true, batteryPercent: 56, thermal: .nominal, lidClosed: false, sleepDisabled: false),
            now: now, launchAtLogin: false, dryRun: false)
    }
}
