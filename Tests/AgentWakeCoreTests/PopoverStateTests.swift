import AgentWakeCore
import Foundation
import Testing

@Suite struct PopoverSamples {
    @Test func busyNightShowsWorkflowTruncated() throws {
        let state = PopoverState.sampleBusyNight(now: t0)
        #expect(state.agentCount == 12)
        #expect(state.headline == "12 agents au travail")
        #expect(state.sessions.count == 2)

        let workflow = try #require(state.sessions.first)
        #expect(workflow.name == "Application AgentWake pour Mac")
        #expect(workflow.children.count == 5)
        #expect(workflow.hiddenChildCount == 4)
        #expect(workflow.hiddenChildrenLabel == "+ 4 autres")
        #expect(workflow.children.map(\.name) == ["build:scan", "build:policy", "build:power", "build:control", "build:ui"])

        #expect(state.sessions[1].children.count == 1)
        #expect(state.sessions[1].hiddenChildrenLabel == nil)
        #expect(state.waiting.map(\.name) == ["Gym tracker"])
        #expect(state.lidAwake == .holding)
        #expect(state.shutdown.detail == "armé, extinction 2 min après le dernier agent")
        #expect(state.bar == BarItemState(symbol: .shutdownArmed, count: 12))
        #expect(state.countdownSecondsLeft == nil)
    }

    @Test func emptySample() {
        let state = PopoverState.sampleEmpty(now: t0)
        #expect(state.isEmpty)
        #expect(state.headline == "Personne au travail")
        #expect(state.bar == BarItemState(symbol: .idle, count: nil))
        #expect(state.shutdown.detail == "désarmé")
        #expect(state.lidAwake.detail == "inactif")
    }

    @Test func oneAgentHeadlineIsSingular() {
        let state = PopoverState(
            snapshot: Snapshot(takenAt: t0, sessions: [session("a", status: .busy)]), policy: .initial,
            settings: .defaults, power: .unknown, now: t0, launchAtLogin: false, dryRun: false)
        #expect(state.headline == "1 agent au travail")
    }

    @Test(arguments: [(6, 6, 0), (7, 5, 2), (1, 1, 0)])
    func truncationRule(children: Int, shown: Int, hidden: Int) throws {
        let snapshot = Snapshot(takenAt: t0, sessions: [session("a", status: .busy, children: children)])
        let state = PopoverState(
            snapshot: snapshot, policy: .initial, settings: .defaults, power: .unknown, now: t0,
            launchAtLogin: false, dryRun: false)
        let row = try #require(state.sessions.first)
        #expect(row.children.count == shown)
        #expect(row.hiddenChildCount == hidden)
        #expect(row.hiddenChildrenLabel == (hidden == 0 ? nil : "+ \(hidden) autres"))
    }

    @Test func countdownIsExposedForThePanel() {
        let state = PopoverState(
            snapshot: .empty(at: t0), policy: PolicyState(shutdown: .countdown(grace: 120, endsAt: t0 + 30)),
            settings: .defaults, power: .unknown, now: t0, launchAtLogin: false, dryRun: false)
        #expect(state.countdownSecondsLeft == 30)
    }
}

@Test(arguments: [
    (LidAwakeState.holding, LidAwakeScope.always, "actif · en permanence"),
    (.holding, .agents, "actif"),
    (.ready, .always, "prêt, aucun agent"),
    (.releasedThermal, .always, "coupé : température"),
])
func lidDetailSaysAlwaysOnlyWhileItHoldsWithThatScope(_ lid: LidAwakeState, _ scope: LidAwakeScope, _ expected: String) {
    var settings = Settings.defaults
    settings.lidAwake = true
    settings.lidAwakeScope = scope
    let state = PopoverState(
        snapshot: .empty(at: t0), policy: PolicyState(lidAwake: lid), settings: settings, power: .unknown,
        now: t0, launchAtLogin: false, dryRun: false)
    #expect(state.lidAwakeDetail == expected)
}

@Test func sessionNotesSaySuspendedAndIdleCommands() {
    #expect(PopoverState.SessionRow(id: "a", name: "a", since: t0).note == nil)
    #expect(PopoverState.SessionRow(id: "a", name: "a", since: t0, suspended: true).note == "suspendue")
    #expect(PopoverState.SessionRow(id: "a", name: "a", since: t0, backgroundShellCount: 1, idleShellCount: 1).note
        == "1 commande inactive (ignorée pour la veille)")
    #expect(PopoverState.SessionRow(id: "a", name: "a", since: t0, backgroundShellCount: 3, suspended: true, idleShellCount: 2).note
        == "suspendue · 1 commande en arrière-plan · 2 commandes inactives (ignorées pour la veille)")
}

@Test func sessionRowsShowBackgroundShells() {
    let busy = PopoverState.SessionRow(id: "a", name: "Build", since: t0 - 600, backgroundShellCount: 1)
    #expect(busy.note == "1 commande en arrière-plan")
    #expect(busy.accessibilityLabel(now: t0) == "Build, 1 commande en arrière-plan, au travail depuis 10 min")
    let two = PopoverState.SessionRow(id: "a", name: "Build", since: t0, backgroundShellCount: 2)
    #expect(two.note == "2 commandes en arrière-plan")
    // Nothing in the background: the existing label.
    #expect(PopoverState.SessionRow(id: "a", name: "Build", since: t0 - 60).accessibilityLabel(now: t0)
        == "Build, au travail depuis 1 min")
}

@Test func anIdleSessionWorkingThroughShellsOnlyIsReadAsInactiveSince() {
    for status in [SessionStatus.idle, .unknown] {
        let row = PopoverState.SessionRow(id: "a", name: "Serveur", since: t0 - 1200, backgroundShellCount: 2, status: status)
        #expect(row.accessibilityLabel(now: t0) == "Serveur, inactive depuis 20 min, 2 commandes en arrière-plan")
    }
    // With a subagent, or busy, the stretch of work is what `since` measures.
    let withChild = PopoverState.SessionRow(
        id: "a", name: "Serveur", since: t0 - 1200,
        children: [.init(id: "c", name: "c", kind: .agent, since: t0 - 60)], backgroundShellCount: 2, status: .idle)
    #expect(withChild.accessibilityLabel(now: t0).hasSuffix("au travail depuis 20 min"))
    // A session's status reaches its row.
    let snapshot = Snapshot(takenAt: t0, sessions: [
        AgentSession(id: "s", pid: 1, name: "Serveur", status: .idle, since: t0 - 1200, cwd: "/w", backgroundShellCount: 1),
    ])
    let state = PopoverState(
        snapshot: snapshot, policy: .initial, settings: .defaults, power: .unknown, now: t0, launchAtLogin: false, dryRun: false)
    #expect(state.sessions.first?.accessibilityLabel(now: t0) == "Serveur, inactive depuis 20 min, 1 commande en arrière-plan")
}

private func waitingState(waitingFor seconds: TimeInterval, shutdown: ShutdownState) -> PopoverState {
    let snapshot = Snapshot(takenAt: t0, sessions: [
        AgentSession(id: "w", pid: 2, name: "Gym tracker", status: .waiting, since: t0 - seconds, cwd: "/w", waitingFor: "input needed"),
    ])
    return PopoverState(
        snapshot: snapshot, policy: PolicyState(shutdown: shutdown), settings: .defaults, power: .unknown, now: t0,
        launchAtLogin: false, dryRun: false)
}

@Test func aWaitingSessionHoldingTheWorkIsExplainedInTheHeadlineAndTheShutdownRow() {
    let armed = ShutdownState.armed(grace: 120, workSeen: true, idleSince: nil)
    let state = waitingState(waitingFor: 180, shutdown: armed)
    #expect(state.waitingHoldSeconds == 420)
    #expect(state.headline == "Personne au travail · 1 session en attente (encore 7 min)")
    #expect(state.shutdownDetail == "armé, attend la fin de l’attente (encore 7 min), puis extinction après 2 min")
    #expect(state.shutdown.code == "armed")

    // Disarmed: only the headline changes.
    let disarmed = waitingState(waitingFor: 580, shutdown: .disarmed)
    #expect(disarmed.headline == "Personne au travail · 1 session en attente (encore 20 s)")
    #expect(disarmed.shutdownDetail == "désarmé")
}

@Test func theExistingStringsStayWhenNoWaitingSessionHoldsTheWork() {
    let armed = ShutdownState.armed(grace: 120, workSeen: true, idleSince: t0 - 30)
    let past = waitingState(waitingFor: 900, shutdown: armed)
    #expect(past.waitingHoldSeconds == nil)
    #expect(past.headline == "Personne au travail")
    #expect(past.shutdownDetail == "armé, extinction 2 min après le dernier agent")
    let busy = PopoverState.sampleBusyNight(now: t0)
    #expect(busy.headline == "12 agents au travail")
    #expect(busy.shutdownDetail == "armé, extinction 2 min après le dernier agent")
}

@Test func theLidRowSaysTheMacCannotSleepWhileOurOneCannotBeReset() {
    func state(sleepDisabled: Bool, privilege: PrivilegeStatus = .missing, owns: Bool = true) -> PopoverState {
        var power = PowerReadings.unknown
        power.sleepDisabled = sleepDisabled
        return PopoverState(
            snapshot: Snapshot(takenAt: t0, sessions: []), policy: PolicyState(lidAwake: .needsPermission),
            settings: .defaults, power: power, now: t0, launchAtLogin: false, dryRun: false,
            privilege: privilege, ownsSleepDisabled: owns)
    }
    #expect(state(sleepDisabled: true).sleepDisabledStuck)
    #expect(state(sleepDisabled: true).lidAwakeDetail == "Le Mac ne peut pas se mettre en veille (SleepDisabled=1)")
    #expect(state(sleepDisabled: false).lidAwakeDetail == "autorisation requise")
    #expect(!state(sleepDisabled: true, owns: false).sleepDisabledStuck)
    #expect(!state(sleepDisabled: true, privilege: .installed).sleepDisabledStuck)
}

@Test func pluralIsSingularForZeroAndOne() {
    #expect(Wording.plural(0, "seconde") == "seconde")
    #expect(Wording.plural(1, "seconde") == "seconde")
    #expect(Wording.plural(2, "seconde") == "secondes")
    #expect(Wording.plural(2, "œil", "yeux") == "yeux")
    #expect(PopoverState.SessionRow(id: "a", name: "a", since: t0, hiddenChildCount: 1).hiddenChildrenLabel == "+ 1 autre")
}
