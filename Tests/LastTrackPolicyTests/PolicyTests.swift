import LastTrackCore
import LastTrackPolicy
import Foundation
import Testing

// MARK: - Timeline harness

private let t0 = Date(timeIntervalSince1970: 1_796_524_340)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

/// What the shutdown state must look like after a row.
private enum ShutdownExpect: Equatable {
    case disarmed
    case waitingForWork(grace: TimeInterval)
    case armed(grace: TimeInterval)
    case idle(grace: TimeInterval, since: TimeInterval)
    case countdown(endsAt: TimeInterval)

    func matches(_ state: ShutdownState) -> Bool {
        switch (self, state) {
        case (.disarmed, .disarmed):
            return true
        case (.waitingForWork(let g), .armed(let sg, false, nil)):
            return g == sg
        case (.armed(let g), .armed(let sg, true, nil)):
            return g == sg
        case (.idle(let g, let since), .armed(let sg, true, let idle?)):
            return g == sg && idle == at(since)
        case (.countdown(let endsAt), .countdown(_, let date)):
            return date == at(endsAt)
        default:
            return false
        }
    }
}

/// One tick of a timeline: the inputs, then what must hold afterwards. `nil` = not checked.
///
/// The app ticks every 2 s, so `run` fills the time since the previous row with ticks 2 s apart
/// carrying that row's inputs (no commands). `slept: true` leaves the gap empty instead: the Mac
/// was asleep, and the row's tick reports the whole gap as `sleptFor`. Expected effects cover the filler ticks and the row together.
private struct Row {
    var t: TimeInterval
    var slept = false
    var working = 0
    /// Offsets (relative to `t0`) at which waiting sessions started waiting.
    var waiting: [TimeInterval] = []
    var power = PowerReadings.unknown
    var privilege = PrivilegeStatus.installed
    var commands: [UserCommand] = []
    var shutdown: ShutdownExpect?
    var lid: LidAwakeState?
    /// Expected effects, ignoring `.log` lines.
    var effects: [PolicyEffect]?

    init(
        _ t: TimeInterval, slept: Bool = false, working: Int = 0, waiting: [TimeInterval] = [], power: PowerReadings = .unknown,
        privilege: PrivilegeStatus = .installed, commands: [UserCommand] = [],
        shutdown: ShutdownExpect? = nil, lid: LidAwakeState? = nil, effects: [PolicyEffect]? = nil
    ) {
        self.t = t
        self.slept = slept
        self.working = working
        self.waiting = waiting
        self.power = power
        self.privilege = privilege
        self.commands = commands
        self.shutdown = shutdown
        self.lid = lid
        self.effects = effects
    }
}

/// The effects a lid or shutdown timeline checks: no `.log`, no `.holdIdleAssertion`, which
/// follows its own setting (see the idle-awake tests and `idleEffects`), and no `.notify`, which
/// follows its own rules (see `NotificationPolicyTests`).
private func nonLog(_ effects: [PolicyEffect]) -> [PolicyEffect] {
    effects.filter {
        switch $0 {
        case .log, .holdIdleAssertion, .notify: false
        default: true
        }
    }
}

/// The idle-assertion effects only.
private func idleEffects(_ effects: [PolicyEffect]) -> [Bool] {
    effects.compactMap {
        if case .holdIdleAssertion(let held) = $0 { return held }
        return nil
    }
}

private func input(
    _ t: TimeInterval, working: Int = 0, waiting: [TimeInterval] = [], power: PowerReadings = .unknown,
    settings: Settings, privilege: PrivilegeStatus = .installed, commands: [UserCommand] = [],
    sleptFor: TimeInterval = 0
) -> PolicyInput {
    PolicyInput(
        now: at(t),
        work: SnapshotSummary(
            workingCount: working,
            waiting: waiting.enumerated().map { WaitingSession(sessionID: "w\($0.offset)", since: at($0.element)) }),
        power: power, settings: settings, privilege: privilege, commands: commands, sleptFor: sleptFor)
}

/// Runs the rows in order, feeding the state back, and applies `.saveSettings` the way the app does.
@discardableResult
private func run(
    _ rows: [Row], settings initial: Settings = .defaults, state initialState: PolicyState = .initial,
    sourceLocation: SourceLocation = #_sourceLocation
) -> (state: PolicyState, settings: Settings) {
    var state = initialState
    var settings = initial
    var previous: Row?
    for (index, row) in rows.enumerated() {
        var fillerEffects: [PolicyEffect] = []
        let sleptFor = row.slept ? row.t - (previous?.t ?? row.t) : 0
        if let previous, !row.slept {
            var t = previous.t + Tunables.tickInterval
            while t < row.t {
                let filler = Policy.step(
                    state,
                    input(
                        t, working: previous.working, waiting: previous.waiting, power: previous.power,
                        settings: settings, privilege: previous.privilege))
                for case .saveSettings(let saved) in filler.effects { settings = saved }
                fillerEffects += nonLog(filler.effects)
                state = filler.state
                t += Tunables.tickInterval
            }
        }
        previous = row
        var step = Policy.step(
            state,
            input(
                row.t, working: row.working, waiting: row.waiting, power: row.power, settings: settings,
                privilege: row.privilege, commands: row.commands, sleptFor: sleptFor))
        step.effects = fillerEffects + step.effects
        for case .saveSettings(let saved) in step.effects { settings = saved }
        let label = "row \(index) (t=\(row.t))"
        if let expected = row.shutdown {
            #expect(expected.matches(step.state.shutdown), "\(label): shutdown \(step.state.shutdown)", sourceLocation: sourceLocation)
        }
        if let expected = row.lid {
            #expect(step.state.lidAwake == expected, "\(label): lid \(step.state.lidAwake)", sourceLocation: sourceLocation)
        }
        if let expected = row.effects {
            #expect(nonLog(step.effects) == expected, "\(label): effects \(nonLog(step.effects))", sourceLocation: sourceLocation)
        }
        // Whatever the row, each held flag must mirror its own state.
        #expect(
            step.state.sleepDisabledRequested == (step.state.lidAwake == .holding), "\(label): requested flag",
            sourceLocation: sourceLocation)
        #expect(
            step.state.idleAssertionHeld == (step.state.idleAwake == .holding), "\(label): assertion flag",
            sourceLocation: sourceLocation)
        state = step.state
    }
    return (state, settings)
}

/// `unreadable` defaults to what the probe reports: on battery without a charge.
private func battery(
    _ percent: Int?, onBattery: Bool = true, thermal: ThermalLevel = .nominal, unreadable: Bool? = nil
) -> PowerReadings {
    PowerReadings(
        onBattery: onBattery, batteryPercent: percent, thermal: thermal, lidClosed: false, sleepDisabled: false,
        batteryUnreadable: unreadable ?? (onBattery && percent == nil))
}

private let lidOn = UserCommand.setLidAwake(on: true, scope: nil)
private let hold: [PolicyEffect] = [.setSleepDisabled(true)]
private let release: [PolicyEffect] = [.setSleepDisabled(false)]

private func lidSettings(scope: LidAwakeScope = .agents, floor: Int = 15) -> Settings {
    Settings(lidAwake: true, lidAwakeScope: scope, batteryFloor: floor)
}

// MARK: - Fresh state

@Test func freshStateIsNeverArmedAndQuietStepsEmitNothing() {
    #expect(PolicyState.initial.shutdown == .disarmed)
    run([
        Row(0, shutdown: .disarmed, lid: .off, effects: []),
        Row(2, working: 3, shutdown: .disarmed, lid: .off, effects: []),
        Row(4, shutdown: .disarmed, lid: .off, effects: []),
        Row(100_000, shutdown: .disarmed, lid: .off, effects: []),
    ])
}

@Test func quietTickProducesNoEffectAtAllNotEvenLogs() {
    let step = Policy.step(.initial, input(0, settings: .defaults))
    #expect(step.effects.isEmpty)
    #expect(step.state == PolicyState(lastTickAt: at(0)), "only the tick time moves")
}

@Test func stepIsDeterministic() {
    let state = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: at(5)), lastWorkAt: at(3))
    let value = input(40, working: 1, power: battery(12), settings: lidSettings(), commands: [.disarmShutdown])
    #expect(Policy.step(state, value) == Policy.step(state, value))
}

// MARK: - Shutdown timelines

@Test func armWithWorkPresentThenCountdownThenShutdownExactlyOnce() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 120), effects: []),
        Row(2, working: 1, shutdown: .armed(grace: 120), effects: []),
        Row(10, working: 0, shutdown: .idle(grace: 120, since: 10), effects: []),
        Row(129, shutdown: .idle(grace: 120, since: 10), effects: []),
        Row(130, shutdown: .countdown(endsAt: 190), effects: [.countdownStarted(endsAt: at(190))]),
        Row(160, shutdown: .countdown(endsAt: 190), effects: []),
        Row(189, shutdown: .countdown(endsAt: 190), effects: []),
        Row(190, shutdown: .disarmed, effects: [.shutdown]),
        Row(192, shutdown: .disarmed, effects: []),
        Row(250, shutdown: .disarmed, effects: []),
    ])
}

@Test func countdownFiresOnTheFirstTickAtItsDeadline() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 10)]),
        Row(1, shutdown: .idle(grace: 10, since: 1)),
        Row(11, shutdown: .countdown(endsAt: 71)),
        Row(78, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func armWithoutWorkWaitsForWorkToStartFirst() {
    run([
        Row(0, commands: [.armShutdown(grace: nil)], shutdown: .waitingForWork(grace: 120), effects: []),
        Row(500, shutdown: .waitingForWork(grace: 120), effects: []),
        Row(10_000, shutdown: .waitingForWork(grace: 120), effects: []),
        Row(10_002, working: 2, shutdown: .armed(grace: 120), effects: []),
        Row(10_010, shutdown: .idle(grace: 120, since: 10_010)),
        Row(10_130, shutdown: .countdown(endsAt: 10_190), effects: [.countdownStarted(endsAt: at(10_190))]),
    ])
}

@Test func workResumingInsideGraceRestartsTheFullGrace() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: nil)]),
        Row(10, shutdown: .idle(grace: 120, since: 10)),
        Row(100, shutdown: .idle(grace: 120, since: 10)),
        Row(102, working: 1, shutdown: .armed(grace: 120), effects: []),
        Row(110, shutdown: .idle(grace: 120, since: 110)),
        Row(229, shutdown: .idle(grace: 120, since: 110), effects: []),
        Row(230, shutdown: .countdown(endsAt: 290), effects: [.countdownStarted(endsAt: at(290))]),
    ])
}

@Test func workResumingDuringCountdownBacksOutAndStopsThePanel() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 30)]),
        Row(1, shutdown: .idle(grace: 30, since: 1)),
        Row(31, shutdown: .countdown(endsAt: 91), effects: [.countdownStarted(endsAt: at(91))]),
        Row(60, working: 1, shutdown: .armed(grace: 30), effects: [.countdownStopped]),
        Row(62, working: 1, shutdown: .armed(grace: 30), effects: []),
        Row(70, shutdown: .idle(grace: 30, since: 70)),
        Row(100, shutdown: .countdown(endsAt: 160), effects: [.countdownStarted(endsAt: at(160))]),
        Row(160, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func userCancelDuringCountdownDisarmsAndNeverShutsDown() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(1, shutdown: .countdown(endsAt: 61), effects: [.countdownStarted(endsAt: at(61))]),
        Row(30, commands: [.cancelCountdown], shutdown: .disarmed, effects: [.countdownStopped]),
        Row(61, shutdown: .disarmed, effects: []),
        Row(3000, shutdown: .disarmed, effects: []),
    ])
}

@Test func disarmWhileArmedOrWaitingNeedsNoPanelStop() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 120)),
        Row(2, commands: [.disarmShutdown], shutdown: .disarmed, effects: []),
        Row(4, commands: [.armShutdown(grace: nil)], shutdown: .waitingForWork(grace: 120)),
        Row(6, commands: [.cancelCountdown], shutdown: .disarmed, effects: []),
        Row(8, commands: [.disarmShutdown], shutdown: .disarmed, effects: []),
    ])
}

@Test func armingWhileArmedOrCountingKeepsTheCurrentState() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 30)], shutdown: .armed(grace: 30)),
        Row(2, working: 1, commands: [.armShutdown(grace: 600)], shutdown: .armed(grace: 30)),
        Row(3, shutdown: .idle(grace: 30, since: 3)),
        Row(33, shutdown: .countdown(endsAt: 93)),
        Row(40, commands: [.armShutdown(grace: 600)], shutdown: .countdown(endsAt: 93), effects: []),
    ])
}

@Test func armGraceIsClampedAndFallsBackToSettings() {
    run([Row(0, working: 1, commands: [.armShutdown(grace: -5)], shutdown: .armed(grace: 0))])
    run([Row(0, working: 1, commands: [.armShutdown(grace: 99_999)], shutdown: .armed(grace: 3600))])
    run([Row(0, working: 1, commands: [.armShutdown(grace: .nan)], shutdown: .armed(grace: 120))])
    var custom = Settings.defaults
    custom.grace = 45
    run([Row(0, working: 1, commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 45))], settings: custom)
}

@Test func commandsRunBeforeWork() {
    // Arming and cancelling in the same tick: the later command wins, the order is the array order.
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: nil), .disarmShutdown], shutdown: .disarmed),
        Row(2, working: 1, commands: [.disarmShutdown, .armShutdown(grace: 60)], shutdown: .armed(grace: 60)),
    ])
}

// MARK: - Waiting sessions

@Test func waitingSessionCountsAsWorkOnlyForWaitingPatience() {
    // Patience defaults to 600 s; the session started waiting at t=0.
    run([
        Row(0, waiting: [0], commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 120), effects: []),
        Row(300, waiting: [0], shutdown: .armed(grace: 120)),
        Row(599, waiting: [0], shutdown: .armed(grace: 120)),
        Row(600, waiting: [0], shutdown: .idle(grace: 120, since: 600)),
        Row(719, waiting: [0], shutdown: .idle(grace: 120, since: 600)),
        Row(720, waiting: [0], shutdown: .countdown(endsAt: 780)),
        Row(780, waiting: [0], shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func waitingSessionKeepsTheLidHeldOnlyWhileItCounts() {
    run(
        [
            Row(0, waiting: [0], lid: .holding, effects: hold),
            Row(599, waiting: [0], lid: .holding, effects: []),
            Row(600, waiting: [0], lid: .holding, effects: []),  // last work at t=599, tail still open
            Row(658, waiting: [0], lid: .holding, effects: []),
            Row(659, waiting: [0], lid: .ready, effects: release),
        ], settings: lidSettings())
}

@Test func waitingPatienceSettingIsHonoured() {
    var custom = Settings.defaults
    custom.waitingPatience = 60
    run(
        [
            Row(0, waiting: [0], commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 120)),
            Row(59, waiting: [0], shutdown: .armed(grace: 120)),
            Row(60, waiting: [0], shutdown: .idle(grace: 120, since: 60)),
        ], settings: custom)
}

// MARK: - Lid-awake

@Test func lidAwakeScopeAgentsAcquiresWithWorkAndLingersSixtySeconds() {
    run([
        Row(0, commands: [lidOn], lid: .ready, effects: [.saveSettings(lidSettings())]),
        Row(2, working: 1, lid: .holding, effects: hold),
        Row(4, working: 1, lid: .holding, effects: []),
        Row(6, lid: .holding, effects: []),
        Row(63, lid: .holding, effects: []),  // 59 s after the last work at t=4
        Row(64, lid: .ready, effects: release),
        Row(66, lid: .ready, effects: []),
        Row(70, working: 1, lid: .holding, effects: hold),
    ])
}

@Test func lidAwakeScopeAlwaysHoldsWithoutWorkAndReleasesWhenScopeNarrows() {
    var always = lidSettings(scope: .always)
    run([
        Row(
            0, commands: [.setLidAwake(on: true, scope: .always)], lid: .holding,
            effects: [.saveSettings(always)] + hold),
        Row(10_000, lid: .holding, effects: []),
        Row(
            10_002, commands: [.setLidAwake(on: true, scope: .agents)], lid: .ready,
            effects: [.saveSettings(lidSettings(scope: .agents))] + release),
    ])
    always.lidAwakeScope = .always
    // A scope-less command keeps the scope that is already set.
    run(
        [Row(0, commands: [.setLidAwake(on: true, scope: nil)], lid: .holding, effects: [.saveSettings(always)] + hold)],
        settings: always)
}

@Test func offEndsAScopeOfAlwaysSoAPlainOnHoldsOnlyForWork() {
    let (_, settings) = run([
        Row(0, commands: [.setLidAwake(on: true, scope: .always)], lid: .holding),
        Row(2, commands: [.setLidAwake(on: false, scope: nil)], lid: .off),
    ])
    #expect(settings.lidAwakeScope == .agents)
    #expect(!settings.lidAwake)
    // A scope-less "on" afterwards (a socket client, the popover) holds only while work is present.
    run(
        [
            Row(4, commands: [.setLidAwake(on: true, scope: nil)], lid: .ready, effects: [.saveSettings(lidSettings())]),
            Row(6, working: 1, lid: .holding),
        ], settings: settings)
    // Even an "off" that names a scope resets it.
    let (_, offAlways) = run([Row(0, commands: [.setLidAwake(on: false, scope: .always)], lid: .off)], settings: lidSettings(scope: .always))
    #expect(offAlways.lidAwakeScope == .agents)
}

@Test func turningTheSwitchOffReleasesAndSavesOnce() {
    var off = lidSettings()
    off.lidAwake = false
    run(
        [
            Row(0, working: 1, lid: .holding, effects: hold),
            Row(2, working: 1, commands: [.setLidAwake(on: false, scope: nil)], lid: .off, effects: [.saveSettings(off)] + release),
            Row(4, working: 1, lid: .off, effects: []),
        ], settings: lidSettings())
}

@Test func setSleepDisabledIsEmittedOnlyOnChange() {
    var state = PolicyState.initial
    var settings = lidSettings()
    var emitted: [Bool] = []
    var expectedToggles = 0
    var held = false
    let pattern = [0, 0, 1, 1, 1, 0, 0, 1, 0, 1, 1, 0]
    var clock = 0.0
    for working in pattern {
        // 70 s steps: the 60 s tail is always over, so hold follows work exactly.
        clock += 70
        let step = Policy.step(state, input(clock, working: working, settings: settings))
        for case .saveSettings(let saved) in step.effects { settings = saved }
        for case .setSleepDisabled(let value) in step.effects { emitted.append(value) }
        if (working > 0) != held {
            held = working > 0
            expectedToggles += 1
        }
        state = step.state
    }
    #expect(emitted.count == expectedToggles)
    #expect(zip(emitted, emitted.dropFirst()).allSatisfy { $0 != $1 })
}

@Test func missingPrivilegeKeepsTheSwitchOnButNeedsPermission() {
    run(
        [
            Row(0, working: 1, privilege: .missing, lid: .needsPermission, effects: []),
            Row(2, working: 1, privilege: .unknown, lid: .needsPermission, effects: []),
            Row(4, working: 1, privilege: .installed, lid: .holding, effects: hold),
            Row(6, working: 1, privilege: .missing, lid: .needsPermission, effects: release),
            Row(8, working: 1, privilege: .missing, lid: .needsPermission, effects: []),
        ], settings: lidSettings())
    // Even scope always holds nothing without the rule.
    run([Row(0, privilege: .missing, lid: .needsPermission, effects: [])], settings: lidSettings(scope: .always))
}

@Test func batteryGuardReleasesBelowFloorAndRecoversWithHysteresis() {
    run(
        [
            Row(0, working: 1, power: battery(40), lid: .holding, effects: hold),
            Row(2, working: 1, power: battery(15), lid: .holding, effects: []),  // at the floor: still fine
            Row(4, working: 1, power: battery(14), lid: .releasedBattery(percent: 14), effects: release),
            Row(6, working: 1, power: battery(13), lid: .releasedBattery(percent: 13), effects: []),
            Row(8, working: 1, power: battery(19), lid: .releasedBattery(percent: 19), effects: []),
            Row(10, working: 1, power: battery(20), lid: .holding, effects: hold),
            Row(12, working: 1, power: battery(16), lid: .holding, effects: []),  // no flapping once re-acquired
        ], settings: lidSettings())
}

@Test func batteryGuardClearsOnACAtAnyCharge() {
    run(
        [
            Row(0, working: 1, power: battery(5), lid: .releasedBattery(percent: 5), effects: []),
            Row(2, working: 1, power: battery(5, onBattery: false), lid: .holding, effects: hold),
        ], settings: lidSettings())
}

@Test func batteryGuardHoldsReleaseWhenTheChargeBecomesUnreadable() {
    run(
        [
            Row(0, working: 1, power: battery(10), lid: .releasedBattery(percent: 10)),
            Row(2, working: 1, power: battery(nil), lid: .releasedBattery(percent: 10), effects: []),
            Row(4, working: 1, power: battery(nil, onBattery: false), lid: .holding, effects: hold),
        ], settings: lidSettings())
    // One unreadable reading never trips the guard by itself.
    run([Row(0, working: 1, power: battery(nil), lid: .holding, effects: hold)], settings: lidSettings())
}

@Test func anExistingBatteryThatCannotBeReadReleasesAfterThreeTicks() {
    let unreadable = battery(nil, onBattery: false, unreadable: true)
    run(
        [
            Row(0, working: 1, lid: .holding, effects: hold),
            Row(2, working: 1, power: unreadable, lid: .holding, effects: []),
            Row(4, working: 1, power: unreadable, lid: .holding, effects: []),
            Row(6, working: 1, power: unreadable, lid: .releasedBattery(percent: nil), effects: release),
            Row(8, working: 1, power: unreadable, lid: .releasedBattery(percent: nil), effects: []),
            // Readable again but under floor + hysteresis: still released.
            Row(10, working: 1, power: battery(18), lid: .releasedBattery(percent: 18), effects: []),
            Row(12, working: 1, power: battery(20), lid: .holding, effects: hold),
        ], settings: lidSettings())
    // On battery without a charge counts as unreadable too.
    run(
        [
            Row(0, working: 1, power: battery(nil), lid: .holding),
            Row(2, working: 1, power: battery(nil), lid: .holding),
            Row(4, working: 1, power: battery(nil), lid: .releasedBattery(percent: nil)),
        ], settings: lidSettings())
    #expect(LidAwakeState.releasedBattery(percent: nil).detail == "paused: battery unreadable")
    #expect(Language.withLanguage(.french) { LidAwakeState.releasedBattery(percent: nil).detail }
        == "coupé\u{00A0}: batterie illisible")
}

@Test func aDesktopWithUnknownReadingsHolds() {
    run(
        [
            Row(0, working: 1, power: .unknown, lid: .holding, effects: hold),
            Row(100, working: 1, power: .unknown, lid: .holding, effects: []),
        ], settings: lidSettings())
}

@Test func theUnreadableCountRestartsAfterAGoodReading() {
    let unreadable = battery(nil, onBattery: false, unreadable: true)
    run(
        [
            Row(0, working: 1, power: unreadable, lid: .holding),
            Row(2, working: 1, power: unreadable, lid: .holding),
            Row(4, working: 1, power: battery(80, onBattery: false), lid: .holding),
            Row(6, working: 1, power: unreadable, lid: .holding),
            Row(8, working: 1, power: unreadable, lid: .holding),
        ], settings: lidSettings())
}

@Test func batteryFloorFromSettingsIsUsed() {
    run(
        [
            Row(0, working: 1, power: battery(29), lid: .releasedBattery(percent: 29)),
            Row(2, working: 1, power: battery(34), lid: .releasedBattery(percent: 34)),
            Row(4, working: 1, power: battery(35), lid: .holding),
        ], settings: lidSettings(floor: 30))
}

@Test func aFloorOfZeroStillReleasesUnderFivePercent() {
    run(
        [
            Row(0, working: 1, power: battery(6), lid: .holding, effects: hold),
            Row(2, working: 1, power: battery(4), lid: .releasedBattery(percent: 4), effects: release),
        ], settings: lidSettings(floor: 0))
}

@Test func thermalGuardReleasesWhenSeriousAndRecoversAtFairOrNominal() {
    run(
        [
            Row(0, working: 1, power: battery(80, onBattery: false, thermal: .fair), lid: .holding, effects: hold),
            Row(2, working: 1, power: battery(80, onBattery: false, thermal: .serious), lid: .releasedThermal, effects: release),
            Row(4, working: 1, power: battery(80, onBattery: false, thermal: .critical), lid: .releasedThermal, effects: []),
            Row(6, working: 1, power: battery(80, onBattery: false, thermal: .serious), lid: .releasedThermal, effects: []),
            Row(8, working: 1, power: battery(80, onBattery: false, thermal: .fair), lid: .holding, effects: hold),
            Row(10, working: 1, power: battery(80, onBattery: false, thermal: .nominal), lid: .holding, effects: []),
        ], settings: lidSettings())
}

@Test func guardsApplyToScopeAlwaysToo() {
    run(
        [
            Row(0, power: battery(50), lid: .holding, effects: hold),
            Row(2, power: battery(9), lid: .releasedBattery(percent: 9), effects: release),
            Row(4, power: battery(50, thermal: .critical), lid: .releasedThermal, effects: []),
            Row(6, power: battery(50), lid: .holding, effects: hold),
        ], settings: lidSettings(scope: .always))
}

@Test func twoGuardsKeepTheReasonAlreadyShown() {
    run(
        [
            Row(0, working: 1, power: battery(10), lid: .releasedBattery(percent: 10)),
            Row(2, working: 1, power: battery(10, thermal: .serious), lid: .releasedBattery(percent: 10)),
            Row(4, working: 1, power: battery(50, thermal: .serious), lid: .releasedThermal),
            Row(6, working: 1, power: battery(10, thermal: .serious), lid: .releasedThermal),
            Row(8, working: 1, power: battery(10), lid: .releasedBattery(percent: 10)),
        ], settings: lidSettings())
}

@Test func guardReleaseDuringTheTailAndRearmAfterwards() {
    // Work ended 10 s ago, then the battery guard trips: released, and stays released after recovery
    // only until the tail is over.
    run(
        [
            Row(0, working: 1, lid: .holding, effects: hold),
            Row(2, lid: .holding, effects: []),  // work ended after t=0
            Row(10, power: battery(10), lid: .releasedBattery(percent: 10), effects: release),
            Row(20, lid: .holding, effects: hold),  // AC again, tail (60 s from t=0) still open
            Row(60, lid: .ready, effects: release),
        ], settings: lidSettings())
}

// MARK: - Idle-awake (correction D)

/// One tick of an idle-awake timeline; filler ticks 2 s apart carry the previous row's inputs.
private struct IdleRow {
    var t: TimeInterval
    var working = 0
    var power = PowerReadings.unknown
    var commands: [UserCommand] = []
    var idle: IdleAwakeState?
    /// Expected `.holdIdleAssertion` values over the filler ticks and the row.
    var held: [Bool]?

    init(
        _ t: TimeInterval, working: Int = 0, power: PowerReadings = .unknown, commands: [UserCommand] = [],
        idle: IdleAwakeState? = nil, held: [Bool]? = nil
    ) {
        self.t = t
        self.working = working
        self.power = power
        self.commands = commands
        self.idle = idle
        self.held = held
    }
}

@discardableResult
private func runIdle(
    _ rows: [IdleRow], settings initial: Settings = .defaults, privilege: PrivilegeStatus = .installed,
    shutdownIssued: Bool = false, sourceLocation: SourceLocation = #_sourceLocation
) -> [PolicyEffect] {
    var state = PolicyState.initial
    var settings = initial
    var previous: IdleRow?
    var all: [PolicyEffect] = []
    for (index, row) in rows.enumerated() {
        var effects: [PolicyEffect] = []
        if let previous {
            var t = previous.t + Tunables.tickInterval
            while t < row.t {
                let filler = Policy.step(
                    state, input(t, working: previous.working, power: previous.power, settings: settings, privilege: privilege),
                    shutdownIssued: shutdownIssued)
                effects += filler.effects
                state = filler.state
                t += Tunables.tickInterval
            }
        }
        previous = row
        let step = Policy.step(
            state,
            input(row.t, working: row.working, power: row.power, settings: settings, privilege: privilege, commands: row.commands),
            shutdownIssued: shutdownIssued)
        effects += step.effects
        for case .saveSettings(let saved) in effects { settings = saved }
        let label = "row \(index) (t=\(row.t))"
        if let expected = row.idle {
            #expect(step.state.idleAwake == expected, "\(label): idle \(step.state.idleAwake)", sourceLocation: sourceLocation)
        }
        if let expected = row.held {
            #expect(idleEffects(effects) == expected, "\(label): \(idleEffects(effects))", sourceLocation: sourceLocation)
        }
        #expect(step.state.idleAssertionHeld == (step.state.idleAwake == .holding), "\(label)", sourceLocation: sourceLocation)
        all += effects
        state = step.state
    }
    return all
}

private func sleepDisabledEffects(_ effects: [PolicyEffect]) -> [Bool] {
    effects.compactMap {
        if case .setSleepDisabled(let on) = $0 { return on }
        return nil
    }
}

@Test func workWithTheLidOffHoldsOnlyTheIdleAssertion() {
    let effects = runIdle([
        IdleRow(0, idle: .ready, held: []),
        IdleRow(2, working: 1, idle: .holding, held: [true]),
        IdleRow(4, working: 1, idle: .holding, held: []),
    ])
    #expect(sleepDisabledEffects(effects).isEmpty)
    // Without the privilege too: the assertion needs none.
    runIdle([IdleRow(0, working: 1, idle: .holding, held: [true])], privilege: .missing)
}

@Test func theIdleAssertionLingersSixtySecondsAfterTheWork() {
    runIdle([
        IdleRow(0, working: 1, idle: .holding, held: [true]),
        IdleRow(2, idle: .holding, held: []),  // last work at t=0
        IdleRow(59, idle: .holding, held: []),
        IdleRow(60, idle: .ready, held: [false]),
        IdleRow(62, working: 1, idle: .holding, held: [true]),
    ])
}

@Test func theIdleAssertionFollowsTheBatteryGuardWithItsHysteresis() {
    runIdle([
        IdleRow(0, working: 1, power: battery(40), idle: .holding, held: [true]),
        IdleRow(2, working: 1, power: battery(14), idle: .releasedBattery(percent: 14), held: [false]),
        IdleRow(4, working: 1, power: battery(19), idle: .releasedBattery(percent: 19), held: []),
        IdleRow(6, working: 1, power: battery(20), idle: .holding, held: [true]),
        IdleRow(8, working: 1, power: battery(16), idle: .holding, held: []),
    ])
}

@Test func theIdleAssertionIsReleasedWhenHot() {
    runIdle([
        IdleRow(0, working: 1, idle: .holding, held: [true]),
        IdleRow(2, working: 1, power: battery(80, onBattery: false, thermal: .serious), idle: .releasedThermal, held: [false]),
        IdleRow(4, working: 1, power: battery(80, onBattery: false, thermal: .fair), idle: .holding, held: [true]),
    ])
}

@Test func theSettingOffReleasesAndNeverHolds() {
    var off = Settings.defaults
    off.keepAwakeWhileWorking = false
    runIdle([
        IdleRow(0, working: 1, idle: .holding, held: [true]),
        IdleRow(2, working: 1, commands: [.setKeepAwakeWhileWorking(false)], idle: .off, held: [false]),
        IdleRow(100, working: 1, idle: .off, held: []),
    ])
    runIdle([IdleRow(0, working: 1, idle: .off, held: []), IdleRow(50, working: 3, idle: .off, held: [])], settings: off)
    let step = Policy.step(.initial, input(0, working: 1, settings: .defaults, commands: [.setKeepAwakeWhileWorking(false)]))
    #expect(step.effects.contains(.saveSettings(off)))
}

@Test func theLidAndTheIdleHoldsAreIndependent() {
    // Lid on with work: both effects.
    let both = Policy.step(.initial, input(0, working: 1, settings: lidSettings()))
    #expect(sleepDisabledEffects(both.effects) == [true])
    #expect(idleEffects(both.effects) == [true])
    // Lid off again: only SleepDisabled goes, the assertion stays while work is present.
    let lidOff = Policy.step(both.state, input(2, working: 1, settings: lidSettings(), commands: [.setLidAwake(on: false, scope: nil)]))
    #expect(sleepDisabledEffects(lidOff.effects) == [false])
    #expect(idleEffects(lidOff.effects).isEmpty)
    #expect(lidOff.state.idleAwake == .holding)
    // Scope always without work: SleepDisabled only.
    let always = Policy.step(.initial, input(0, settings: lidSettings(scope: .always)))
    #expect(sleepDisabledEffects(always.effects) == [true])
    #expect(idleEffects(always.effects).isEmpty)
    // The idle setting off with the lid holding: SleepDisabled only.
    var noIdle = lidSettings()
    noIdle.keepAwakeWhileWorking = false
    let lidOnly = Policy.step(PolicyState(idleAwake: .off), input(0, working: 1, settings: noIdle))
    #expect(sleepDisabledEffects(lidOnly.effects) == [true])
    #expect(idleEffects(lidOnly.effects).isEmpty)
}

@Test func nothingIsHeldOnceAShutdownWasIssued() {
    let effects = runIdle(
        [IdleRow(0, working: 1, idle: .ready, held: []), IdleRow(40, working: 2, idle: .ready, held: [])],
        settings: lidSettings(scope: .always), shutdownIssued: true)
    #expect(sleepDisabledEffects(effects).isEmpty)
    // A held assertion is released in the step that fires the shutdown, before it.
    var state = PolicyState(shutdown: .countdown(grace: 0, endsAt: at(60)), idleAssertionHeld: true, idleAwake: .holding)
    state.lastWorkAt = at(30)
    let fired = Policy.step(state, input(60, settings: .defaults))
    #expect(fired.effects.filter { if case .log = $0 { false } else { true } } == [.holdIdleAssertion(false), .shutdown])
}

@Test func uncertainOrBlindWorkNeverHoldsTheIdleAssertion() {
    let summary = SnapshotSummary(workingCount: 0, uncertainCount: 2, scanFailed: true)
    let step = Policy.step(.initial, PolicyInput(now: at(0), work: summary, power: .unknown, settings: .defaults, privilege: .installed))
    #expect(idleEffects(step.effects).isEmpty)
    #expect(step.state.idleAwake == .ready)
}

// MARK: - Shutdown and lid together

@Test func shutdownReleasesTheLidBeforeItFires() {
    run(
        [
            Row(0, working: 1, commands: [.armShutdown(grace: 0)], lid: .holding, effects: hold),
            Row(2, shutdown: .countdown(endsAt: 62), lid: .holding, effects: [.countdownStarted(endsAt: at(62))]),
            Row(62, shutdown: .disarmed, lid: .ready, effects: release + [.shutdown]),
        ], settings: lidSettings(scope: .always))
}

@Test func shutdownDoesNotAcquireTheLidInTheSameStep() {
    // Scope always switched on in the very tick the countdown ends: nothing is held, then shutdown.
    var state = PolicyState(shutdown: .countdown(grace: 0, endsAt: at(10)))
    state.lastWorkAt = at(-100)
    let step = Policy.step(
        state, input(10, settings: .defaults, commands: [.setLidAwake(on: true, scope: .always)]))
    #expect(nonLog(step.effects).last == .shutdown)
    #expect(!step.effects.contains(.setSleepDisabled(true)))
    #expect(step.state.sleepDisabledRequested == false)
    #expect(step.state.shutdown == .disarmed)
}

@Test func afterAShutdownTheLidStaysReleasedOnlyWhenTheAppSaysItWasIssued() {
    let settings = lidSettings(scope: .always)
    var state = PolicyState(
        lidAwake: .holding, shutdown: .countdown(grace: 0, endsAt: at(60)), sleepDisabledRequested: true,
        idleAssertionHeld: true, lastWorkAt: at(-100))
    let fired = Policy.step(state, input(60, settings: settings))
    #expect(nonLog(fired.effects) == release + [.shutdown])
    state = fired.state

    // Without the flag the next tick holds again: this is why the app must pass it.
    #expect(nonLog(Policy.step(state, input(62, working: 1, settings: settings)).effects) == hold)

    // With it, nothing is acquired over many ticks, with or without work.
    for t in stride(from: 62.0, through: 200, by: 2) {
        let step = Policy.step(state, input(t, working: Int(t) % 3 == 0 ? 1 : 0, settings: settings), shutdownIssued: true)
        #expect(nonLog(step.effects).isEmpty, "t=\(t): \(step.effects)")
        #expect(step.state.lidAwake == .ready)
        #expect(!step.state.sleepDisabledRequested && !step.state.idleAssertionHeld)
        state = step.state
    }
}

@Test func shutdownIssuedReleasesAHoldThatSomehowRemained() {
    let state = PolicyState(lidAwake: .holding, sleepDisabledRequested: true, idleAssertionHeld: true, lastWorkAt: at(0))
    let step = Policy.step(state, input(2, working: 1, settings: lidSettings()), shutdownIssued: true)
    #expect(nonLog(step.effects) == release)
    #expect(step.state.lidAwake == .ready)
}

@Test func shutdownIssuedChangesNothingElse() {
    // The two-argument step is the flagged one with `false`; the flag only touches the lid.
    let state = PolicyState(shutdown: .armed(grace: 30, workSeen: true, idleSince: at(0)), lastWorkAt: at(-5))
    let value = input(40, settings: .defaults, commands: [.setLidAwake(on: false, scope: nil)])
    #expect(Policy.step(state, value) == Policy.step(state, value, shutdownIssued: false))
    #expect(Policy.step(state, value).state.shutdown == Policy.step(state, value, shutdownIssued: true).state.shutdown)
}

@Test func shutdownDoesNotNeedALidReleaseWhenNothingWasHeld() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(2, shutdown: .countdown(endsAt: 62)),
        Row(62, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

// MARK: - Odd clocks

/// One step from `state` at `t` with the given work, default settings.
private func stepAt(_ t: TimeInterval, from state: PolicyState, working: Int = 0, slept: TimeInterval = 0) -> PolicyStep {
    Policy.step(state, input(t, working: working, settings: .defaults, sleptFor: slept))
}

private func logs(_ step: PolicyStep) -> [String] {
    step.effects.compactMap {
        if case .log(let line) = $0 { return line }
        return nil
    }
}

@Test func aSleepOfMoreThanTenSecondsRestartsTheGraceInFull() {
    let state = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: at(0)), lastTickAt: at(100))
    let step = stepAt(111, from: state, slept: 11)
    #expect(step.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(111)))
    #expect(logs(step).contains("shutdown: the Mac slept 11 s, grace period restarted"))
}

@Test(arguments: [2.0, 10.0])
func aSleepOfTenSecondsOrLessKeepsTheGrace(_ slept: TimeInterval) {
    let state = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: at(0)), lastTickAt: at(100))
    let step = stepAt(100 + slept, from: state, slept: slept)
    #expect(step.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(0)))
    #expect(logs(step).isEmpty)
}

@Test func aSleepDuringTheCountdownRestartsItInsteadOfFiring() {
    // 3 s were left at the last tick; the Mac slept 30 s.
    let state = PolicyState(shutdown: .countdown(grace: 120, endsAt: at(103)), lastTickAt: at(100))
    let step = stepAt(130, from: state, slept: 30)
    #expect(!step.effects.contains(.shutdown))
    #expect(step.state.shutdown == .countdown(grace: 120, endsAt: at(190)))
    #expect(step.effects.contains(.countdownStarted(endsAt: at(190))))
    #expect(logs(step).contains("shutdown: the Mac slept 30 s, countdown restarted"))
}

@Test func aSlowTickWithoutSleepKeepsTheGraceRunning() {
    // The previous tick's effects took 25 s (a SleepDisabled write and its read-back); the Mac
    // stayed awake, so the idle time keeps counting.
    let state = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: at(50)), lastTickAt: at(100))
    let step = stepAt(125, from: state)
    #expect(step.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(50)))
    #expect(logs(step).isEmpty)

    let due = stepAt(175, from: step.state)
    #expect(due.state.shutdown == .countdown(grace: 120, endsAt: at(235)), "the grace ends on time")
}

@Test func slowTicksDuringTheCountdownStillFire() {
    var state = PolicyState(shutdown: .countdown(grace: 120, endsAt: at(160)), lastTickAt: at(100))
    var fired = false
    for t in stride(from: 125.0, through: 175, by: 25) {
        let step = stepAt(t, from: state)
        #expect(!step.effects.contains { if case .countdownStarted = $0 { return true }; return false })
        fired = fired || step.effects.contains(.shutdown)
        state = step.state
    }
    #expect(fired)
    #expect(state.shutdown == .disarmed)
}

@Test func workPresentAfterASleepStillWins() {
    let state = PolicyState(shutdown: .countdown(grace: 120, endsAt: at(103)), lastTickAt: at(100))
    let step = stepAt(130, from: state, working: 1, slept: 30)
    #expect(step.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: nil))
    #expect(nonLog(step.effects) == [.countdownStopped])
}

@Test func aTickBeforeTheLastOneReanchorsAsAClockGoingBack() {
    let counting = PolicyState(shutdown: .countdown(grace: 120, endsAt: at(130)), lastTickAt: at(100))
    let step = stepAt(95, from: counting)
    #expect(step.state.shutdown == .countdown(grace: 120, endsAt: at(155)))
    #expect(logs(step).contains("shutdown: clock went back, countdown restarted"))

    let idle = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: at(50)), lastTickAt: at(100))
    #expect(stepAt(95, from: idle).state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(95)))
}

@Test func theTickTimeMovesOnDisarmedStepsSoArmingAfterASleepIsNoGap() {
    var state = stepAt(0, from: .initial).state
    state = stepAt(5000, from: state).state  // the Mac slept, disarmed
    #expect(state.lastTickAt == at(5000))
    var step = Policy.step(state, input(5002, working: 1, settings: .defaults, commands: [.armShutdown(grace: 120)]))
    step = stepAt(5004, from: step.state)
    #expect(step.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(5004)))
    #expect(!logs(step).contains { $0.contains("slept") })
}

@Test func timeJumpingForwardDuringCountdownRestartsTheCountdownInsteadOfShuttingDown() {
    let hours: TimeInterval = 5 * 3600
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 120)]),
        Row(10, shutdown: .idle(grace: 120, since: 10)),
        Row(130, shutdown: .countdown(endsAt: 190)),
        // The Mac slept from t=132 and woke 5 h later.
        Row(hours, slept: true, shutdown: .countdown(endsAt: hours + 60), effects: [.countdownStarted(endsAt: at(hours + 60))]),
        Row(hours + 30, shutdown: .countdown(endsAt: hours + 60), effects: []),
        Row(hours + 60, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func regularTicksInsideTheCountdownKeepTheTimeLeft() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(2, shutdown: .countdown(endsAt: 62)),
        Row(50, shutdown: .countdown(endsAt: 62), effects: []),
        Row(62, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func timeJumpingForwardJustPastTheDeadlineStillDoesNotSkipTheCountdown() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(2, shutdown: .countdown(endsAt: 62)),
        Row(62 + 11, slept: true, shutdown: .countdown(endsAt: 73 + 60), effects: [.countdownStarted(endsAt: at(133))]),
    ])
}

@Test func timeJumpingForwardWhileIdleRestartsTheGraceAndShowsAFullCountdown() {
    let hours: TimeInterval = 3 * 3600
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 120)]),
        Row(10, shutdown: .idle(grace: 120, since: 10)),
        Row(hours, slept: true, shutdown: .idle(grace: 120, since: hours), effects: []),
        Row(hours + 120, shutdown: .countdown(endsAt: hours + 180), effects: [.countdownStarted(endsAt: at(hours + 180))]),
        Row(hours + 180, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func timeJumpingForwardWithWorkOnWakeCancelsEverything() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(2, shutdown: .countdown(endsAt: 62)),
        Row(50_000, slept: true, working: 1, shutdown: .armed(grace: 0), effects: [.countdownStopped]),
    ])
}

@Test func timeGoingBackwardsDuringCountdownNeverFiresAndReanchors() {
    run([
        Row(0, working: 1, commands: [.armShutdown(grace: 0)]),
        Row(2, shutdown: .countdown(endsAt: 62)),
        Row(-3600, shutdown: .countdown(endsAt: -3540), effects: [.countdownStarted(endsAt: at(-3540))]),
        Row(-3598, shutdown: .countdown(endsAt: -3540), effects: []),
        Row(-3540, shutdown: .disarmed, effects: [.shutdown]),
    ])
}

@Test func timeGoingBackwardsWhileIdleRestartsTheGraceWithoutFiring() {
    run([
        Row(1000, working: 1, commands: [.armShutdown(grace: 120)]),
        Row(1010, shutdown: .idle(grace: 120, since: 1010)),
        Row(1100, shutdown: .idle(grace: 120, since: 1010)),
        Row(50, shutdown: .idle(grace: 120, since: 50), effects: []),
        Row(52, shutdown: .idle(grace: 120, since: 50), effects: []),
        Row(170, shutdown: .countdown(endsAt: 230)),
    ])
}

@Test func timeGoingBackwardsDoesNotExtendTheLidTailOrHoldPastIt() {
    run(
        [
            Row(10_000, working: 1, lid: .holding, effects: hold),
            Row(0, lid: .holding, effects: []),  // clock back by hours: tail restarts from here
            Row(59, lid: .holding, effects: []),
            Row(60, lid: .ready, effects: release),
        ], settings: lidSettings())
}

@Test func timeGoingBackwardsWithWaitingSessionsDoesNotCrash() {
    run(
        [
            Row(1000, waiting: [1000], commands: [.armShutdown(grace: nil)], shutdown: .armed(grace: 120)),
            Row(0, waiting: [1000], shutdown: .armed(grace: 120), effects: []),
        ])
}

@Test func forwardJumpReleasesTheLidTail() {
    run(
        [
            Row(0, working: 1, lid: .holding, effects: hold),
            Row(6 * 3600, slept: true, lid: .ready, effects: release),
        ], settings: lidSettings())
}

// MARK: - Invariants over random timelines

private struct SeededGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
}

@Test func randomTimelinesNeverBreakTheSafetyInvariants() {
    var rng = SeededGenerator(state: 42)
    let tolerance = Tunables.tickInterval * 5
    for _ in 0..<300 {
        var state = PolicyState.initial
        var settings = lidSettings(scope: rng.int(0...1) == 0 ? .agents : .always)
        settings.grace = TimeInterval(rng.int(0...200))
        var clock = 0.0
        var issued = false
        for _ in 0..<150 {
            var slept = 0.0
            var advance = 2.0
            switch rng.int(0...9) {
            case 0:  // slept
                slept = TimeInterval(rng.int(3_600...50_000))
                advance = slept
            case 1: advance = -TimeInterval(rng.int(1...50_000))  // clock went back
            case 2: advance = TimeInterval(rng.int(11...40))  // a slow tick, the Mac awake
            default: break
            }
            clock += advance
            var commands: [UserCommand] = []
            switch rng.int(0...30) {
            case 0: commands = [.armShutdown(grace: nil)]
            case 1: commands = [.disarmShutdown]
            case 2: commands = [.cancelCountdown]
            case 3: commands = [.setLidAwake(on: rng.int(0...1) == 0, scope: nil)]
            default: break
            }
            let value = input(
                clock, working: rng.int(0...3) == 0 ? 1 : 0,
                power: battery(rng.int(0...100), onBattery: rng.int(0...1) == 0, thermal: ThermalLevel.allCases[rng.int(0...3)]),
                settings: settings, privilege: rng.int(0...9) == 0 ? .missing : .installed, commands: commands,
                sleptFor: slept)
            let step = Policy.step(state, value, shutdownIssued: issued)
            for case .saveSettings(let saved) in step.effects { settings = saved }
            if issued {
                #expect(step.state.lidAwake != .holding && !step.effects.contains(.setSleepDisabled(true)))
                #expect(step.state.idleAwake != .holding && !step.effects.contains(.holdIdleAssertion(true)))
            }

            let fired = step.effects.filter { $0 == .shutdown }.count
            #expect(fired <= 1)
            if fired == 1 {
                guard case .countdown(_, let endsAt) = state.shutdown else {
                    Issue.record("shutdown fired from \(state.shutdown)")
                    return
                }
                let late = value.now.timeIntervalSince(endsAt)
                // Never early; late by at most a tick, or by the slow tick that crossed the deadline.
                #expect(late >= 0 && late <= max(tolerance, advance), "fired \(late) s after the deadline")
                #expect(step.state.shutdown == .disarmed)
                #expect(step.state.sleepDisabledRequested == false)
                #expect(step.state.idleAssertionHeld == false)
                // The release, when there is one, comes before the shutdown.
                #expect(step.effects.last(where: { $0 != .shutdown && nonLogEffect($0) }) != .setSleepDisabled(true))
                // Half of the runs model a real shutdown, the other half a dry run that carries on.
                issued = rng.int(0...1) == 0
            }
            if case .countdown(_, let endsAt) = step.state.shutdown {
                #expect(endsAt.timeIntervalSince(value.now) <= Tunables.countdownDuration + tolerance)
            }
            #expect(step.state.sleepDisabledRequested == (step.state.lidAwake == .holding))
            #expect(step.state.idleAssertionHeld == (step.state.idleAwake == .holding))
            if !settings.lidAwake || value.privilege != .installed {
                #expect(step.state.lidAwake != .holding)
            }
            state = step.state
        }
    }
}

private func nonLogEffect(_ effect: PolicyEffect) -> Bool {
    if case .log = effect { return false }
    return true
}

// MARK: - Logging

@Test func stateChangesLogOneLineAndNothingElseDoes() {
    var state = PolicyState(idleAwake: .off)
    var logs: [[String]] = []
    let rows: [(TimeInterval, Int, [UserCommand])] = [
        (0, 1, [.armShutdown(grace: 0)]),  // logs: armed
        (2, 1, []),  // steady state: no log
        (4, 0, []),  // grace starts and, with grace 0, the countdown starts
        (6, 0, []),  // steady
        (64, 0, []),  // fires
    ]
    var settings = Settings.defaults
    settings.keepAwakeWhileWorking = false
    for (t, working, commands) in rows {
        let step = Policy.step(state, input(t, working: working, settings: settings, commands: commands))
        logs.append(step.effects.compactMap { if case .log(let line) = $0 { line } else { nil } })
        state = step.state
    }
    #expect(logs[0].count == 1)
    #expect(logs[1].isEmpty)
    #expect(logs[2].count >= 1)
    #expect(logs[3].isEmpty)
    #expect(logs[4].count == 1)
}

@Test func lidTransitionsLogAndPercentRefreshDoesNot() {
    var state = PolicyState(idleAwake: .off)
    var settings = lidSettings()
    settings.keepAwakeWhileWorking = false
    var counts: [Int] = []
    for (t, percent) in [(0.0, 50), (2, 14), (4, 13), (6, 12)] {
        let step = Policy.step(state, input(t, working: 1, power: battery(percent), settings: settings))
        counts.append(step.effects.filter { if case .log = $0 { true } else { false } }.count)
        state = step.state
    }
    #expect(counts == [1, 1, 0, 0])
}

// MARK: - Lost hold

private func holdingInput(_ t: TimeInterval, sleepDisabled: Bool, owns: Bool) -> PolicyInput {
    PolicyInput(
        now: at(t), work: SnapshotSummary(workingCount: 1),
        power: PowerReadings(onBattery: false, batteryPercent: nil, thermal: .nominal, lidClosed: true, sleepDisabled: sleepDisabled),
        settings: lidSettings(), privilege: .installed, ownsSleepDisabled: owns)
}

@Test func aHoldLostWhileOursIsAskedAgainAtMostEvery30Seconds() {
    var state = Policy.step(.initial, holdingInput(0, sleepDisabled: false, owns: false)).state
    #expect(state.lidAwake == .holding)
    var reasserts: [TimeInterval] = []
    var t: TimeInterval = 2
    while t <= 70 {
        let step = Policy.step(state, holdingInput(t, sleepDisabled: false, owns: true))
        if step.effects.contains(.setSleepDisabled(true)) { reasserts.append(t) }
        state = step.state
        t += 2
    }
    #expect(reasserts == [2, 32, 62])
}

@Test func noReassertionWithoutOurFlagOrWhenItReadsOne() {
    var state = Policy.step(.initial, holdingInput(0, sleepDisabled: false, owns: false)).state
    for t in stride(from: 2.0, through: 40, by: 2) {
        let notOurs = Policy.step(state, holdingInput(t, sleepDisabled: false, owns: false))
        #expect(nonLog(notOurs.effects).isEmpty)
        let fine = Policy.step(state, holdingInput(t, sleepDisabled: true, owns: true))
        #expect(nonLog(fine.effects).isEmpty)
        state = notOurs.state
    }
}

// MARK: - Sessions whose state cannot be told

private func summaryInput(_ t: TimeInterval, _ summary: SnapshotSummary, settings: Settings = .defaults, commands: [UserCommand] = []) -> PolicyInput {
    PolicyInput(now: at(t), work: summary, power: .unknown, settings: settings, privilege: .installed, commands: commands)
}

@Test func anUncertainSessionAfterWorkNeverLetsTheCountdownStart() {
    // An old-format session was busy at arming; then a new-format one reports "working" (decoded
    // as unknown) while the old one goes idle.
    var state = Policy.step(.initial, summaryInput(0, SnapshotSummary(workingCount: 1), commands: [.armShutdown(grace: 10)])).state
    for t in stride(from: 2.0, through: 600, by: 2) {
        let step = Policy.step(state, summaryInput(t, SnapshotSummary(workingCount: 0, uncertainCount: 1)))
        #expect(!step.effects.contains { if case .countdownStarted = $0 { return true }; return false })
        #expect(!step.effects.contains(.shutdown))
        state = step.state
    }
    #expect(state.shutdown == .armed(grace: 10, workSeen: true, idleSince: nil))
}

@Test func aBlindScanCancelsARunningCountdown() {
    let state = PolicyState(shutdown: .countdown(grace: 10, endsAt: at(50)), lastTickAt: at(0))
    let step = Policy.step(state, summaryInput(2, SnapshotSummary(workingCount: 0, scanFailed: true)))
    #expect(step.state.shutdown == .armed(grace: 10, workSeen: true, idleSince: nil))
    #expect(nonLog(step.effects) == [.countdownStopped])
}

@Test func uncertaintyAloneIsNeitherWorkSeenNorAReasonToHold() {
    let settings = Settings(lidAwake: true, lidAwakeScope: .agents)
    var state = Policy.step(.initial, summaryInput(0, .none, settings: settings, commands: [.armShutdown(grace: 10)])).state
    for t in stride(from: 2.0, through: 100, by: 2) {
        let step = Policy.step(state, summaryInput(t, SnapshotSummary(workingCount: 0, uncertainCount: 2, scanFailed: true), settings: settings))
        #expect(!step.effects.contains(.setSleepDisabled(true)))
        state = step.state
    }
    #expect(state.shutdown == .armed(grace: 10, workSeen: false, idleSince: nil))
    #expect(state.lidAwake == .ready)
}

@Test func theGraceStartsOnceTheUncertaintyClears() {
    var state = Policy.step(.initial, summaryInput(0, SnapshotSummary(workingCount: 1), commands: [.armShutdown(grace: 10)])).state
    state = Policy.step(state, summaryInput(2, SnapshotSummary(workingCount: 0, uncertainCount: 1))).state
    state = Policy.step(state, summaryInput(4, .none)).state
    #expect(state.shutdown == .armed(grace: 10, workSeen: true, idleSince: at(4)))
}

// MARK: - Work that holds off the shutdown but keeps nothing awake

@Test func workThatDoesNotCountForTheHoldsBlocksTheCountdownAndHoldsNothing() {
    // One working session that does not count for the holds (suspended, or idle shells only).
    let paused = SnapshotSummary(workingCount: 1, holdWorkingCount: 0)
    var state = PolicyState()
    var effects: [PolicyEffect] = []
    let settings = lidSettings()
    for t in stride(from: 0.0, through: 400, by: 2) {
        let step = Policy.step(
            state, PolicyInput(
                now: at(t), work: paused, power: .unknown, settings: settings, privilege: .installed,
                commands: t == 0 ? [.armShutdown(grace: 10)] : []))
        effects += step.effects
        state = step.state
    }
    #expect(state.shutdown == .armed(grace: 10, workSeen: true, idleSince: nil), "the countdown never starts")
    #expect(!effects.contains(.countdownStarted(endsAt: at(10))))
    #expect(idleEffects(effects).isEmpty)
    #expect(sleepDisabledEffects(effects).isEmpty)
    #expect(state.lidAwake == .ready && state.idleAwake == .ready)

    // A suspended waiting session alike.
    let waiting = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "w", since: at(0), countsForHolds: false)])
    #expect(!WorkRule.isHoldWorkPresent(waiting, now: at(10), waitingPatience: 600))
    #expect(WorkRule.blocksShutdown(waiting, now: at(10), waitingPatience: 600))
}
