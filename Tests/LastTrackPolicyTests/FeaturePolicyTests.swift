import LastTrackCore
import LastTrackPolicy
import Foundation
import Testing

// Sequences for the end action, the manual hold, the lid time limit, the display hold, the lock on
// lid close and the notifications: each walks the policy through time the way the app does, one
// step every 2 s, feeding the state back and applying `.saveSettings`.

private let t0 = Date(timeIntervalSince1970: 1_796_524_340)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private let acOpen = PowerReadings(onBattery: false, batteryPercent: 90, thermal: .nominal, lidClosed: false, sleepDisabled: false)

private func power(
    battery percent: Int? = 90, onBattery: Bool = false, lidClosed: Bool = false, thermal: ThermalLevel = .nominal,
    externalDisplay: Bool = false
) -> PowerReadings {
    PowerReadings(
        onBattery: onBattery, batteryPercent: percent, thermal: thermal, lidClosed: lidClosed, sleepDisabled: false,
        externalDisplayConnected: externalDisplay)
}

private let busy = SnapshotSummary(workingCount: 1)
private let nobody = SnapshotSummary(workingCount: 0)

/// The app's tick loop without the system: the clock, the inputs that stay until changed, the
/// policy state and the saved settings.
private struct Sim {
    var state = PolicyState.initial
    var settings: Settings
    var t: TimeInterval = 0
    var work = nobody
    var power = acOpen
    var privilege = PrivilegeStatus.installed
    var shutdownIssued = false
    /// Every effect so far, with the time of its step.
    var history: [(t: TimeInterval, effect: PolicyEffect)] = []

    init(_ settings: Settings = Settings()) { self.settings = settings }

    /// One step at the current time.
    @discardableResult
    mutating func step(_ commands: [UserCommand] = [], sleptFor: TimeInterval = 0) -> [PolicyEffect] {
        let input = PolicyInput(
            now: at(t), work: work, power: power, settings: settings, privilege: privilege, commands: commands,
            sleptFor: sleptFor)
        let step = Policy.step(state, input, shutdownIssued: shutdownIssued)
        for case .saveSettings(let saved) in step.effects { settings = saved }
        state = step.state
        history += step.effects.map { (t, $0) }
        // The flags mirror the states whatever happens.
        #expect(state.sleepDisabledRequested == (state.lidAwake == .holding))
        #expect(state.idleAssertionHeld == (state.idleAwake == .holding))
        return step.effects
    }

    /// Steps every 2 s until `end` (inclusive), returning their effects.
    @discardableResult
    mutating func run(until end: TimeInterval) -> [PolicyEffect] {
        var effects: [PolicyEffect] = []
        while t + Tunables.tickInterval <= end {
            t += Tunables.tickInterval
            effects += step()
        }
        return effects
    }

    /// The Mac sleeps `seconds`, then one step reports it.
    @discardableResult
    mutating func sleep(_ seconds: TimeInterval) -> [PolicyEffect] {
        t += seconds
        return step(sleptFor: seconds)
    }

    /// The wall clock is set to `time` (back or forward) with the Mac awake; one step.
    @discardableResult
    mutating func jumpClock(to time: TimeInterval) -> [PolicyEffect] {
        t = time
        return step()
    }

    func times(of effect: PolicyEffect) -> [TimeInterval] { history.filter { $0.effect == effect }.map(\.t) }
    var notifications: [NotificationEvent] {
        history.compactMap { if case .notify(let event) = $0.effect { event } else { nil } }
    }
}

private func actions(_ effects: [PolicyEffect]) -> [PolicyEffect] {
    effects.filter {
        switch $0 {
        case .log, .notify: false
        default: true
        }
    }
}

// MARK: - F1 End action

@Suite struct EndActionSleep {
    @Test func armWorkGraceCountdownThenSleepOnceAndTheSwitchIsOff() {
        var sim = Sim(Settings(grace: 120, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.run(until: 10)
        sim.work = nobody
        sim.run(until: 130)
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(12)))
        let atZero = sim.run(until: 200)
        #expect(sim.times(of: .countdownStarted(endsAt: at(192))) == [132])
        #expect(atZero.filter { $0 == .sleep }.count == 1)
        #expect(!sim.history.contains { $0.effect == .shutdown })
        #expect(sim.state.shutdown == .disarmed)
        #expect(sim.times(of: .sleep) == [192])
        // One-shot: work coming back does not arm it again.
        sim.work = busy
        sim.run(until: 400)
        sim.work = nobody
        sim.run(until: 900)
        #expect(sim.times(of: .sleep) == [192])
    }

    @Test func atZeroEveryHoldIsReleasedBeforeTheSleep() {
        var sim = Sim(Settings(lidAwake: true, grace: 0, endAction: .sleep, keepDisplayOn: true))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.run(until: 4)
        #expect(sim.state.lidAwake == .holding && sim.state.idleAssertionHeld && sim.state.displayAssertionHeld)
        sim.work = nobody
        // The tail keeps the holds 60 s; the countdown is 60 s and starts with the grace of 0.
        sim.run(until: 6)
        guard case .countdown(_, let endsAt) = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        let fired = sim.run(until: endsAt.timeIntervalSince(t0))
        let order = actions(fired)
        #expect(order.last == .sleep)
        // Whatever was still held is released in the same step, before the sleep.
        #expect(!sim.state.sleepDisabledRequested && !sim.state.idleAssertionHeld && !sim.state.displayAssertionHeld)
        #expect(!order.contains(.setSleepDisabled(true)) && !order.contains(.holdIdleAssertion(true)))
    }

    @Test func aLidHoldOfScopeAlwaysIsReleasedForTheSleepAndNotTakenBackBeforeTheMacSleeps() {
        var sim = Sim(Settings(lidAwake: true, lidAwakeScope: .always, grace: 10, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 12)
        guard case .countdown(_, let endsAt) = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        #expect(sim.state.lidAwake == .holding, "scope always holds through the countdown")
        let zero = endsAt.timeIntervalSince(t0)
        sim.run(until: zero - 2)
        #expect(sim.state.lidAwake == .holding && !sim.state.idleAssertionHeld, "the idle hold's tail ended at 60 s")
        let fired = actions(sim.run(until: zero)).filter { if case .saveSettings = $0 { false } else { true } }
        #expect(fired == [.setSleepDisabled(false), .sleep])
        // The sleep ends the scope always; the switch stays on for agents.
        #expect(sim.settings.lidAwake && sim.settings.lidAwakeScope == .agents)
        // `pmset sleepnow` takes a moment: the next ticks must not set SleepDisabled again.
        let quiet = actions(sim.run(until: zero + 30))
        #expect(!quiet.contains(.setSleepDisabled(true)))
        #expect(sim.state.lidAwake == .ready)
        // The Mac slept and woke with the lid closed (a dark wake in a bag): nothing holds it awake.
        sim.power = power(lidClosed: true)
        let woke = actions(sim.sleep(1800))
        #expect(!woke.contains(.setSleepDisabled(true)))
        #expect(sim.state.lidAwake == .ready)
        #expect(sim.state.endActionSleepAt == nil)
        // Work starting later holds again, under the agents scope.
        sim.work = busy
        sim.t += 2
        #expect(actions(sim.step()).contains(.setSleepDisabled(true)))
    }

    @Test func aShutdownLeavesTheScopeAlwaysAlone() {
        var sim = Sim(Settings(lidAwake: true, lidAwakeScope: .always, grace: 0))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.times(of: .shutdown).count == 1)
        #expect(sim.settings.lidAwakeScope == .always)
    }

    @Test func aSleepThatDidNotHappenLetsTheHoldsBackAfterTheQuietPeriod() {
        var sim = Sim(Settings(lidAwake: true, lidAwakeScope: .always, grace: 0, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        let fired = sim.times(of: .sleep)
        #expect(fired.count == 1)
        guard let zero = fired.first else { return }
        // Work comes back while the Mac is still up: nothing is held during the quiet period.
        sim.work = busy
        sim.run(until: zero + Policy.sleepQuietPeriod - 2)
        #expect(sim.state.lidAwake == .ready)
        sim.run(until: zero + Policy.sleepQuietPeriod)
        #expect(sim.state.lidAwake == .holding, "the Mac did not sleep; the switch holds again for the work")
    }

    @Test func aCommandEndsTheQuietPeriod() {
        var sim = Sim(Settings(grace: 0, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.state.endActionSleepAt != nil)
        sim.t += 2
        sim.step([.startManualHold(.untilTurnedOff)])
        #expect(sim.state.endActionSleepAt == nil)
        #expect(sim.state.idleAssertionHeld)
    }

    @Test func cancellingTheSleepCountdownNeverSleeps() {
        var sim = Sim(Settings(grace: 0, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 30)
        #expect(sim.state.shutdown.isArmedOrCounting)
        sim.t += 2
        let cancelled = sim.step([.cancelCountdown])
        #expect(cancelled.contains(.countdownStopped))
        sim.run(until: 600)
        #expect(sim.times(of: .sleep).isEmpty && sim.times(of: .shutdown).isEmpty)
        #expect(sim.state.shutdown == .disarmed)
    }

    @Test func aRealSleepDuringTheGraceOrTheCountdownRestartsIt() {
        var sim = Sim(Settings(grace: 120, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        sim.sleep(3000)
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(3100)), "full grace again")
        sim.run(until: 3220)
        guard case .countdown(_, let endsAt) = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        #expect(endsAt == at(3280))
        sim.run(until: 3250)
        sim.sleep(600)
        #expect(sim.state.shutdown == .countdown(grace: 120, endsAt: at(3910)), "full countdown again")
        #expect(sim.times(of: .sleep).isEmpty)
        sim.run(until: 3910)
        #expect(sim.times(of: .sleep) == [3910])
    }

    @Test func clockJumpsNeverMakeTheSleepEarly() {
        var sim = Sim(Settings(grace: 120, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 130)
        guard case .countdown = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        // The Mac sleeps until the next day: a full countdown again, not an instant sleep. (A
        // forward jump is told from a slow tick only by the measured sleep, as for the shutdown.)
        sim.sleep(86_400 - 130)
        #expect(sim.times(of: .sleep).isEmpty)
        #expect(sim.state.shutdown == .countdown(grace: 120, endsAt: at(86_460)))
        // Back by an hour: re-anchored, still a full countdown.
        sim.jumpClock(to: 82_800)
        #expect(sim.times(of: .sleep).isEmpty)
        #expect(sim.state.shutdown == .countdown(grace: 120, endsAt: at(82_860)))
        sim.run(until: 82_860)
        #expect(sim.times(of: .sleep) == [82_860])
    }

    @Test func aPlainArmUsesTheSavedActionAndAnExplicitOneOverridesIt() {
        // `--action` is saved: a plain arm later repeats it, so the skill always names the action.
        var sim = Sim(Settings(grace: 0))
        sim.work = busy
        sim.step([.armShutdown(grace: nil, action: .sleep)])
        sim.t += 2
        sim.step([.disarmShutdown])
        sim.t += 2
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.times(of: .sleep).count == 1 && sim.times(of: .shutdown).isEmpty)

        sim.work = busy
        sim.t += 2
        sim.step([.armShutdown(grace: nil, action: .shutdown)])
        sim.work = nobody
        sim.run(until: 300)
        #expect(sim.times(of: .shutdown).count == 1 && sim.times(of: .sleep).count == 1)
        #expect(sim.settings.endAction == .shutdown)
    }

    @Test func armingWithAnActionSavesItAndTheCountdownKeepsIt() throws {
        var sim = Sim(Settings(grace: 0))
        sim.work = busy
        sim.step([.armShutdown(grace: nil, action: .sleep)])
        #expect(sim.settings.endAction == .sleep)
        sim.work = nobody
        sim.run(until: 4)
        guard case .countdown = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        // The selector is locked during the countdown: neither path changes the action.
        sim.t += 2
        sim.step([.setConfig(try ConfigAssignment(.endAction, .text("shutdown")))])
        #expect(sim.settings.endAction == .sleep)
        sim.t += 2
        sim.step([.armShutdown(grace: nil, action: .shutdown)])
        #expect(sim.settings.endAction == .sleep)
        sim.run(until: 200)
        #expect(sim.times(of: .sleep).count == 1)
        #expect(sim.times(of: .shutdown).isEmpty)
    }

    @Test func theActionCanChangeWhileArmedBeforeTheCountdown() throws {
        var sim = Sim(Settings(grace: 120))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.t += 2
        let changed = sim.step([.setConfig(try ConfigAssignment(.endAction, .text("sleep")))])
        #expect(changed.contains { if case .saveSettings(let s) = $0 { s.endAction == .sleep } else { false } })
        // Arming again while armed with an action changes the action, not the arming.
        sim.t += 2
        sim.step([.armShutdown(grace: 5, action: .shutdown)])
        #expect(sim.settings.endAction == .shutdown)
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: nil))
    }

    @Test func theShutdownActionStillShutsDown() {
        var sim = Sim(Settings(grace: 0))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.times(of: .shutdown).count == 1)
        #expect(sim.times(of: .sleep).isEmpty)
        #expect(sim.state.endActionSleepAt == nil)
    }
}

// MARK: - Relaunch

@Suite struct Relaunch {
    @Test func aLaunchIsNeverArmedAndHasNoManualHoldWhateverTheSettings() {
        let settings = Settings(
            lidAwake: true, lidAwakeScope: .agents, grace: 0, endAction: .sleep, keepDisplayOn: true,
            notificationsEnabled: true)
        var sim = Sim(settings)
        sim.power = power(lidClosed: true)
        sim.work = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "s1", since: at(-3600))])
        sim.step()
        #expect(sim.state.shutdown == .disarmed)
        #expect(sim.state.manualHold == nil)
        sim.work = nobody
        sim.run(until: 7200)
        #expect(sim.times(of: .sleep).isEmpty && sim.times(of: .shutdown).isEmpty && sim.times(of: .lockScreen).isEmpty)
        // A stretch already past the delay at launch is remembered, not posted again.
        #expect(!sim.notifications.contains { if case .sessionWaiting = $0 { true } else { false } })
    }

    @Test func theInitialStateCarriesNothingOver() {
        let initial = PolicyState.initial
        #expect(initial.shutdown == .disarmed)
        #expect(initial.manualHold == nil)
        #expect(initial.lidHoldSince == nil)
        #expect(!initial.displayAssertionHeld && !initial.sleepDisabledRequested && !initial.idleAssertionHeld)
        #expect(initial.endActionSleepAt == nil)
        #expect(initial.notifications == NotificationMemory())
    }
}

// MARK: - F2 Manual hold

@Suite struct ManualHoldSequences {
    @Test func aTimedHoldKeepsTheIdleHoldThenEndsByItself() {
        var sim = Sim()
        sim.step([.startManualHold(.duration(3600))])
        #expect(sim.state.manualHold == ManualHold(startedAt: at(0), endsAt: at(3600)))
        #expect(sim.state.idleAwake == .holding)
        sim.run(until: 3598)
        #expect(sim.state.manualHold != nil && sim.state.idleAwake == .holding)
        sim.run(until: 3600)
        #expect(sim.state.manualHold == nil)
        // The usual 60 s tail, then nothing.
        sim.run(until: 3660)
        #expect(sim.state.idleAwake == .ready)
        #expect(!sim.state.idleAssertionHeld)
    }

    @Test func itHoldsTheLidOnlyWhenThatSwitchIsOn() {
        var off = Sim()
        off.step([.startManualHold(.untilTurnedOff)])
        #expect(off.state.lidAwake == .off && !off.state.sleepDisabledRequested)
        var on = Sim(Settings(lidAwake: true))
        on.step([.startManualHold(.untilTurnedOff)])
        #expect(on.state.lidAwake == .holding && on.state.sleepDisabledRequested)
    }

    @Test func stopEndsItAndOutOfRangeSpansChangeNothing() {
        var sim = Sim()
        sim.step([.startManualHold(.duration(30))])
        #expect(sim.state.manualHold == nil, "under a minute")
        sim.t += 2
        sim.step([.startManualHold(.until(at(-10)))])
        #expect(sim.state.manualHold == nil, "in the past")
        sim.t += 2
        sim.step([.startManualHold(.until(at(4 + 25 * 3600)))])
        #expect(sim.state.manualHold == nil, "more than 24 h away")
        sim.t += 2
        sim.step([.startManualHold(.until(at(6 + 7200)))])
        #expect(sim.state.manualHold == ManualHold(startedAt: at(6), endsAt: at(7206)))
        sim.t += 2
        sim.step([.startManualHold(.untilTurnedOff)])
        #expect(sim.state.manualHold == ManualHold(startedAt: at(8), endsAt: nil), "a new hold replaces the old")
        sim.t += 2
        sim.step([.stopManualHold])
        #expect(sim.state.manualHold == nil)
    }

    @Test func anArmedEndActionWaitsForItAndFiresAfterItEnds() {
        var sim = Sim(Settings(grace: 120))
        sim.step([.startManualHold(.duration(600))])
        sim.t += 2
        sim.step([.armShutdown(grace: nil)])
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: nil), "the hold counts as work seen")
        sim.run(until: 598)
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: nil))
        sim.run(until: 600)
        #expect(sim.state.shutdown == .armed(grace: 120, workSeen: true, idleSince: at(600)))
        sim.run(until: 720)
        #expect(sim.state.shutdown == .countdown(grace: 120, endsAt: at(780)))
        sim.run(until: 780)
        #expect(sim.times(of: .shutdown) == [780])
    }

    @Test func aHoldExpiringDuringAGracePeriodRestartsTheGraceFromItsEnd() {
        var sim = Sim(Settings(grace: 300, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.state.shutdown == .armed(grace: 300, workSeen: true, idleSince: at(2)))
        // The owner starts a 1 min hold during the grace: the grace stops.
        sim.t += 2
        sim.step([.startManualHold(.duration(60))])
        #expect(sim.state.shutdown == .armed(grace: 300, workSeen: true, idleSince: nil))
        sim.run(until: 162)
        #expect(sim.state.manualHold == nil)
        #expect(sim.state.shutdown == .armed(grace: 300, workSeen: true, idleSince: at(162)), "the full grace from the hold's end")
        sim.run(until: 461)
        #expect(sim.state.shutdown == .armed(grace: 300, workSeen: true, idleSince: at(162)))
        sim.run(until: 462)
        #expect(sim.state.shutdown == .countdown(grace: 300, endsAt: at(522)))
        sim.run(until: 522)
        #expect(sim.times(of: .sleep) == [522])
    }

    @Test func aHoldStartedDuringTheCountdownCancelsIt() {
        var sim = Sim(Settings(grace: 0))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 10)
        guard case .countdown = sim.state.shutdown else {
            Issue.record("no countdown: \(sim.state.shutdown)")
            return
        }
        sim.t += 2
        let effects = sim.step([.startManualHold(.untilTurnedOff)])
        #expect(effects.contains(.countdownStopped))
        #expect(sim.state.shutdown == .armed(grace: 0, workSeen: true, idleSince: nil))
        sim.run(until: 5000)
        #expect(sim.times(of: .shutdown).isEmpty)
    }

    @Test func theGuardsStillApplyToAManualHold() {
        var sim = Sim(Settings(lidAwake: true, batteryFloor: 20))
        sim.step([.startManualHold(.untilTurnedOff)])
        #expect(sim.state.lidAwake == .holding && sim.state.idleAwake == .holding)
        sim.power = power(battery: 15, onBattery: true)
        sim.run(until: 2)
        #expect(sim.state.lidAwake == .releasedBattery(percent: 15))
        #expect(sim.state.idleAwake == .releasedBattery(percent: 15))
        sim.power = power(thermal: .critical)
        sim.run(until: 4)
        #expect(sim.state.lidAwake == .releasedThermal && sim.state.idleAwake == .releasedThermal)
        sim.power = acOpen
        sim.run(until: 6)
        #expect(sim.state.lidAwake == .holding && sim.state.idleAwake == .holding)
    }

    @Test func aSleepThroughTheEndEndsItOnWake() {
        var sim = Sim()
        sim.step([.startManualHold(.duration(3600))])
        sim.sleep(7200)
        #expect(sim.state.manualHold == nil)
    }

    @Test func theClockGoingBackDoesNotLengthenIt() {
        var sim = Sim()
        sim.step([.startManualHold(.duration(3600))])
        sim.run(until: 1000)
        // The clock is set back two hours: the hold keeps its 2600 s left.
        sim.jumpClock(to: -6200)
        #expect(sim.state.manualHold?.secondsLeft(at: at(-6200)) == 2600)
        sim.t = -6200
        sim.run(until: -6200 + 2598)
        #expect(sim.state.manualHold != nil)
        sim.run(until: -6200 + 2600)
        #expect(sim.state.manualHold == nil)
    }

    @Test func itIsNeverAnAgentForTheFinishedNotification() {
        var sim = Sim()
        sim.step([.startManualHold(.duration(60))])
        sim.run(until: 200)
        #expect(sim.notifications.isEmpty)
    }
}

// MARK: - F3a Lid time limit

@Suite struct LidTimeLimit {
    @Test func theCapFiresWhileTheLidIsClosedOnBatteryAndTheSwitchStaysOn() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 1))
        sim.work = busy
        sim.power = power(battery: 80, onBattery: true, lidClosed: true)
        sim.step()
        #expect(sim.state.lidAwake == .holding && sim.state.lidHoldSince == at(0))
        sim.run(until: 3598)
        #expect(sim.state.lidAwake == .holding)
        let fired = sim.run(until: 3600)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
        #expect(fired.contains(.setSleepDisabled(false)))
        #expect(fired.contains(.notify(.lidHoldReleased(.timeLimit(hours: 1)))))
        #expect(sim.settings.lidAwake, "the switch stays on")
        // Still working, battery draining, the lid still closed: nothing is held again, nothing
        // is posted again, and the idle hold carries on under its own rules.
        sim.power = power(battery: 10, onBattery: true, lidClosed: true)
        sim.run(until: 7200)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
        #expect(sim.times(of: .setSleepDisabled(true)) == [0])
        #expect(sim.notifications == [.lidHoldReleased(.timeLimit(hours: 1))])
        #expect(sim.state.idleAwake == .releasedBattery(percent: 10))
    }

    @Test func turningTheSwitchOnAgainStartsANewCount() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 1))
        sim.work = busy
        sim.step()
        sim.run(until: 3600)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
        sim.t += 2
        sim.step([.setLidAwake(on: true, scope: nil)])
        #expect(sim.state.lidAwake == .holding)
        #expect(sim.state.lidHoldSince == at(3602))
        sim.run(until: 3602 + 3598)
        #expect(sim.state.lidAwake == .holding)
        sim.run(until: 3602 + 3600)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
    }

    @Test func anOnRepeatedWhileHoldingDoesNotRenewTheCount() {
        var sim = Sim(Settings(lidAwake: true, lidAwakeScope: .always, lidHoldCapHours: 1))
        sim.power = power(lidClosed: true)
        sim.step()
        #expect(sim.state.lidAwake == .holding && sim.state.lidHoldSince == at(0))
        for minute in [10.0, 20, 30, 40, 50] {
            sim.run(until: minute * 60 - 2)
            sim.t += 2
            sim.step([.setLidAwake(on: true, scope: nil)])
            #expect(sim.state.lidAwake == .holding && sim.state.lidHoldSince == at(0))
        }
        sim.run(until: 3600)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
        #expect(sim.times(of: .setSleepDisabled(false)) == [3600])
    }

    @Test func offThenOnAlsoStartsANewCount() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 1))
        sim.work = busy
        sim.step()
        sim.run(until: 3600)
        sim.t += 2
        sim.step([.setLidAwake(on: false, scope: nil)])
        #expect(sim.state.lidAwake == .off)
        sim.t += 2
        sim.step([.setLidAwake(on: true, scope: nil)])
        #expect(sim.state.lidAwake == .holding)
    }

    @Test func noLimitAtZero() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 0))
        sim.work = busy
        sim.step()
        sim.t = 100 * 3600
        sim.step()
        #expect(sim.state.lidAwake == .holding)
    }

    @Test func aBreakInTheHoldRestartsTheCount() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 1))
        sim.work = busy
        sim.step()
        sim.run(until: 3000)
        sim.work = nobody
        sim.run(until: 3100)
        #expect(sim.state.lidAwake == .ready && sim.state.lidHoldSince == nil)
        sim.work = busy
        sim.run(until: 3102)
        #expect(sim.state.lidHoldSince == at(3102))
        sim.run(until: 3102 + 3598)
        #expect(sim.state.lidAwake == .holding)
    }

    @Test func aLowerLimitSetMidHoldTakesEffectOnTheSameTick() throws {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 12))
        sim.work = busy
        sim.step()
        sim.run(until: 7200)
        sim.t += 2
        let effects = sim.step([.setConfig(try ConfigAssignment(.lidHoldCapHours, .number(2)))])
        #expect(sim.state.lidAwake == .releasedTimeLimit)
        #expect(effects.contains(.notify(.lidHoldReleased(.timeLimit(hours: 2)))))
    }

    @Test func theClockGoingBackDoesNotExtendTheCount() {
        var sim = Sim(Settings(lidAwake: true, lidHoldCapHours: 1))
        sim.work = busy
        sim.step()
        sim.run(until: 3000)
        sim.jumpClock(to: -4200)
        #expect(sim.state.lidHoldSince == at(-4200 - 3000))
        sim.t = -4200
        sim.run(until: -4200 + 600)
        #expect(sim.state.lidAwake == .releasedTimeLimit)
    }

    @Test func theBatteryGuardWinsAndRestartsTheCountWhenItClears() {
        var sim = Sim(Settings(lidAwake: true, batteryFloor: 20, lidHoldCapHours: 1))
        sim.work = busy
        sim.power = power(battery: 50, onBattery: true, lidClosed: true)
        sim.step()
        sim.run(until: 3000)
        sim.power = power(battery: 19, onBattery: true, lidClosed: true)
        let released = sim.run(until: 3002)
        #expect(sim.state.lidAwake == .releasedBattery(percent: 19))
        #expect(released.contains(.notify(.lidHoldReleased(.battery(percent: 19)))))
        sim.power = power(battery: 19, onBattery: false, lidClosed: true)
        sim.run(until: 3004)
        #expect(sim.state.lidAwake == .holding && sim.state.lidHoldSince == at(3004))
    }
}

// MARK: - F9 Display

@Suite struct DisplayHoldSequences {
    @Test func heldWhileWorkingWithTheLidOpenThenReleasedAfterTheTail() {
        var sim = Sim(Settings(keepDisplayOn: true))
        sim.work = busy
        let first = sim.step()
        #expect(first.contains(.holdDisplayAssertion(true)))
        sim.run(until: 100)
        sim.work = nobody
        sim.run(until: 158)
        #expect(sim.state.displayAssertionHeld)
        sim.run(until: 160)
        #expect(!sim.state.displayAssertionHeld)
        #expect(sim.times(of: .holdDisplayAssertion(true)) == [0])
        #expect(sim.times(of: .holdDisplayAssertion(false)) == [160])
    }

    @Test func closingTheLidReleasesItAndOpeningItTakesItBack() {
        var sim = Sim(Settings(keepDisplayOn: true))
        sim.work = busy
        sim.step()
        sim.power = power(lidClosed: true)
        sim.run(until: 2)
        #expect(!sim.state.displayAssertionHeld)
        sim.power = acOpen
        sim.run(until: 4)
        #expect(sim.state.displayAssertionHeld)
    }

    @Test func offByDefaultAndTheSettingTakesEffectOnTheNextTick() throws {
        var sim = Sim()
        sim.work = busy
        sim.step()
        #expect(!sim.state.displayAssertionHeld)
        sim.t += 2
        sim.step([.setConfig(try ConfigAssignment(.keepDisplayOn, .bool(true)))])
        #expect(sim.state.displayAssertionHeld)
        sim.t += 2
        sim.step([.setConfig(try ConfigAssignment(.keepDisplayOn, .bool(false)))])
        #expect(!sim.state.displayAssertionHeld)
    }

    @Test func theGuardsReleaseIt() {
        var sim = Sim(Settings(batteryFloor: 20, keepDisplayOn: true))
        sim.work = busy
        sim.step()
        sim.power = power(battery: 10, onBattery: true)
        sim.run(until: 2)
        #expect(!sim.state.displayAssertionHeld)
        // Hysteresis: 22 % is above the floor but not above floor + 5.
        sim.power = power(battery: 22, onBattery: true)
        sim.run(until: 4)
        #expect(!sim.state.displayAssertionHeld)
        sim.power = power(battery: 26, onBattery: true)
        sim.run(until: 6)
        #expect(sim.state.displayAssertionHeld)
        sim.power = power(thermal: .serious)
        sim.run(until: 8)
        #expect(!sim.state.displayAssertionHeld)
    }

    @Test func aManualHoldKeepsTheDisplayOnToo() {
        var sim = Sim(Settings(keepDisplayOn: true))
        sim.step([.startManualHold(.untilTurnedOff)])
        #expect(sim.state.displayAssertionHeld)
    }

    @Test func nothingIsHeldOnceAShutdownWasIssued() {
        var sim = Sim(Settings(keepDisplayOn: true))
        sim.work = busy
        sim.step()
        sim.shutdownIssued = true
        let effects = sim.run(until: 2)
        #expect(effects.contains(.holdDisplayAssertion(false)))
        #expect(!sim.state.displayAssertionHeld)
    }
}

// MARK: - F10 Lock on lid close

@Suite struct LockOnLidClose {
    private func holdingSim(_ settings: Settings = Settings(lidAwake: true)) -> Sim {
        var sim = Sim(settings)
        sim.work = busy
        sim.step()
        #expect(sim.state.lidAwake == .holding)
        return sim
    }

    @Test func closingTheLidDuringTheHoldLocksOnce() {
        var sim = holdingSim()
        sim.power = power(lidClosed: true)
        sim.run(until: 2)
        #expect(sim.times(of: .lockScreen) == [2])
        sim.run(until: 600)
        #expect(sim.times(of: .lockScreen) == [2], "once per closing")
        // Opened, then closed again: another lock.
        sim.power = acOpen
        sim.run(until: 602)
        sim.power = power(lidClosed: true)
        sim.run(until: 604)
        #expect(sim.times(of: .lockScreen) == [2, 604])
    }

    @Test func noLockWithAnExternalDisplay() {
        var sim = holdingSim()
        sim.power = power(lidClosed: true, externalDisplay: true)
        sim.run(until: 10)
        #expect(sim.times(of: .lockScreen).isEmpty)
    }

    @Test func noLockWhenTheSettingIsOff() {
        var sim = holdingSim(Settings(lidAwake: true, lockOnLidClose: false))
        sim.power = power(lidClosed: true)
        sim.run(until: 10)
        #expect(sim.times(of: .lockScreen).isEmpty)
    }

    @Test func noLockWithoutTheLidHold() {
        // The switch off: the Mac sleeps on its own when the lid closes.
        var off = Sim()
        off.work = busy
        off.step()
        off.power = power(lidClosed: true)
        off.run(until: 10)
        #expect(off.times(of: .lockScreen).isEmpty)
        // The switch on but nothing to hold.
        var ready = Sim(Settings(lidAwake: true))
        ready.step()
        ready.power = power(lidClosed: true)
        ready.run(until: 10)
        #expect(ready.state.lidAwake == .ready)
        #expect(ready.times(of: .lockScreen).isEmpty)
        // Released by a guard.
        var hot = Sim(Settings(lidAwake: true))
        hot.work = busy
        hot.step()
        hot.power = power(lidClosed: true, thermal: .critical)
        hot.run(until: 2)
        #expect(hot.times(of: .lockScreen).isEmpty)
    }

    @Test func aLaunchWithTheLidAlreadyClosedDoesNotLock() {
        var sim = Sim(Settings(lidAwake: true))
        sim.work = busy
        sim.power = power(lidClosed: true)
        sim.step()
        sim.run(until: 20)
        #expect(sim.state.lidAwake == .holding)
        #expect(sim.times(of: .lockScreen).isEmpty)
    }

    @Test func theLockComesAfterTheHoldsAndBeforeTheEndAction() {
        var sim = Sim(Settings(lidAwake: true, keepDisplayOn: true))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.power = power(lidClosed: true)
        sim.t += 2
        let effects = actions(sim.step())
        #expect(effects == [.holdDisplayAssertion(false), .lockScreen])
    }
}

// MARK: - F4 Notifications

@Suite struct NotificationPolicyTests {
    @Test func everyAgentFinishedOncePerRunOfWork() {
        var sim = Sim()
        sim.run(until: 10)
        #expect(sim.notifications.isEmpty, "no run, nothing to finish")
        sim.work = busy
        sim.run(until: 20)
        sim.work = nobody
        sim.run(until: 100)
        #expect(sim.notifications == [.allAgentsFinished])
        sim.work = busy
        sim.run(until: 110)
        sim.work = nobody
        sim.run(until: 200)
        #expect(sim.notifications == [.allAgentsFinished, .allAgentsFinished])
    }

    @Test func notFinishedWhileASessionWaitsIsUncertainOrTheScanIsBlind() {
        var sim = Sim()
        sim.work = busy
        sim.run(until: 10)
        sim.work = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "s1", since: at(12))])
        sim.run(until: 30)
        #expect(!sim.notifications.contains(.allAgentsFinished))
        sim.work = SnapshotSummary(workingCount: 0, uncertainCount: 1)
        sim.run(until: 40)
        sim.work = SnapshotSummary(workingCount: 0, scanFailed: true)
        sim.run(until: 50)
        #expect(!sim.notifications.contains(.allAgentsFinished))
        sim.work = nobody
        sim.run(until: 52)
        #expect(sim.notifications.last == .allAgentsFinished)
    }

    @Test func waitingIsPostedOncePerStretchAfterThirtySeconds() {
        var sim = Sim()
        sim.step()
        sim.work = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "s1", since: at(2))])
        sim.run(until: 30)
        #expect(sim.notifications.isEmpty)
        sim.run(until: 32)
        #expect(sim.notifications == [.sessionWaiting(sessionID: "s1", name: nil)])
        sim.run(until: 900)
        #expect(sim.notifications.count == 1)
        // The session works, then waits again: a new stretch.
        sim.work = busy
        sim.run(until: 910)
        #expect(sim.state.notifications.waitingNotified.isEmpty)
        sim.work = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "s1", since: at(912))])
        sim.run(until: 942)
        #expect(sim.notifications.filter { $0 == .sessionWaiting(sessionID: "s1", name: nil) }.count == 2)
    }

    @Test func eachWaitingSessionHasItsOwnStretch() {
        var sim = Sim()
        sim.step()
        sim.work = SnapshotSummary(workingCount: 1, waiting: [
            WaitingSession(sessionID: "a", since: at(0)), WaitingSession(sessionID: "b", since: at(20)),
        ])
        sim.run(until: 60)
        #expect(sim.notifications == [
            .sessionWaiting(sessionID: "a", name: nil), .sessionWaiting(sessionID: "b", name: nil),
        ])
    }

    @Test func theLidReleaseIsPostedOnlyWhenAHoldWasReleased() {
        var holding = Sim(Settings(lidAwake: true))
        holding.work = busy
        holding.step()
        holding.power = power(thermal: .serious)
        holding.run(until: 2)
        #expect(holding.notifications == [.lidHoldReleased(.thermal)])
        holding.run(until: 100)
        #expect(holding.notifications.count == 1)

        var ready = Sim(Settings(lidAwake: true))
        ready.step()
        ready.power = power(thermal: .serious)
        ready.run(until: 10)
        #expect(ready.notifications.isEmpty, "nothing was held")
    }

    @Test func aGuardStoppingTheCountdownSaysWhichOne() {
        var sim = Sim(Settings(grace: 0, endAction: .sleep))
        sim.work = busy
        sim.step([.armShutdown(grace: nil)])
        sim.work = nobody
        sim.run(until: 10)
        sim.work = SnapshotSummary(workingCount: 0, uncertainCount: 1)
        sim.run(until: 12)
        #expect(sim.notifications.last == .endActionCancelled(action: .sleep, reason: .uncertainSession))
        sim.work = nobody
        sim.run(until: 20)
        sim.work = SnapshotSummary(workingCount: 0, scanFailed: true)
        sim.run(until: 22)
        #expect(sim.notifications.last == .endActionCancelled(action: .sleep, reason: .scanFailed))
        // Work coming back, or the owner, is not a guard.
        sim.work = nobody
        sim.run(until: 30)
        sim.work = busy
        sim.run(until: 32)
        sim.work = nobody
        sim.run(until: 40)
        sim.t += 2
        sim.step([.cancelCountdown])
        #expect(sim.notifications.filter { if case .endActionCancelled = $0 { true } else { false } }.count == 2)
    }

    @Test func notificationsComeLastAndAreDecidedWhateverTheSettings() {
        var sim = Sim(Settings(lidAwake: true, notificationsEnabled: false))
        sim.work = busy
        sim.step()
        sim.work = nobody
        sim.power = power(thermal: .critical)
        sim.t += 2
        let effects = sim.step().filter { if case .log = $0 { false } else { true } }
        #expect(effects.suffix(2) == [.notify(.allAgentsFinished), .notify(.lidHoldReleased(.thermal))])
        #expect(effects.first == .setSleepDisabled(false))
    }
}

// MARK: - F11 setConfig

@Suite struct ConfigCommand {
    @Test func eachAssignmentIsSavedAndUsedOnTheSameTick() throws {
        var sim = Sim()
        sim.work = busy
        sim.step()
        #expect(sim.state.idleAwake == .holding)
        sim.t += 2
        sim.step([.setConfig(try ConfigAssignment(.keepAwakeWhileWorking, .bool(false)))])
        #expect(sim.state.idleAwake == .off)
        #expect(!sim.settings.keepAwakeWhileWorking)
        sim.t += 2
        sim.step([.setConfig(try ConfigAssignment(.batteryFloor, .number(40)))])
        #expect(sim.settings.batteryFloor == 40)
    }

    @Test func theLogNamesTheKeyButNeverTheValue() throws {
        let root = "/private/var/folders/example/claude-profile"
        let step = Policy.step(
            .initial,
            PolicyInput(
                now: t0, work: nobody, power: acOpen, settings: Settings(), privilege: .installed,
                commands: [.setConfig(try ConfigAssignment(.extraClaudeRoots, .list([root])))]))
        let lines = step.effects.compactMap { if case .log(let line) = $0 { line } else { nil } }
        #expect(lines == ["command: set extraClaudeRoots"])
    }
}

// MARK: - Invariants under random sequences

private struct Generator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    mutating func chance(_ inN: Int) -> Bool { int(1...inN) == 1 }
}

@Test func randomSequencesKeepTheEndActionAndHoldInvariants() throws {
    var rng = Generator(state: 7)
    var seen: [String: Int] = [:]
    var timeLimits = 0
    for _ in 0..<300 {
        var state = PolicyState.initial
        var settings = Settings(
            lidAwake: rng.chance(2), lidAwakeScope: rng.chance(2) ? .agents : .always, grace: TimeInterval(rng.int(0...200)),
            endAction: rng.chance(2) ? .sleep : .shutdown, lidHoldCapHours: rng.int(0...2), keepDisplayOn: rng.chance(2))
        var clock = 0.0
        var issued = false
        for _ in 0..<200 {
            var slept = 0.0
            switch rng.int(0...11) {
            case 0:
                slept = TimeInterval(rng.int(11...20_000))
                clock += slept
            case 1: clock -= TimeInterval(rng.int(1...20_000))
            case 2: clock += TimeInterval(rng.int(11...4000))
            default: clock += 2
            }
            var commands: [UserCommand] = []
            switch rng.int(0...40) {
            case 0: commands = [.armShutdown(grace: nil)]
            case 1: commands = [.armShutdown(grace: nil, action: rng.chance(2) ? .sleep : .shutdown)]
            case 2: commands = [.disarmShutdown]
            case 3: commands = [.cancelCountdown]
            case 4: commands = [.setLidAwake(on: rng.chance(2), scope: nil)]
            case 5: commands = [.startManualHold(rng.chance(2) ? .untilTurnedOff : .duration(TimeInterval(rng.int(60...7200))))]
            case 6: commands = [.stopManualHold]
            case 7: commands = [.setConfig(try ConfigAssignment(.endAction, .text(rng.chance(2) ? "sleep" : "shutdown")))]
            case 8: commands = [.setConfig(try ConfigAssignment(.lidHoldCapHours, .number(Double(rng.int(0...2)))))]
            default: break
            }
            let summary = SnapshotSummary(
                workingCount: rng.chance(4) ? 1 : 0,
                waiting: rng.chance(8) ? [WaitingSession(sessionID: "w", since: Date(timeIntervalSince1970: t0.timeIntervalSince1970 + clock - TimeInterval(rng.int(0...1200))))] : [],
                uncertainCount: rng.chance(10) ? 1 : 0, scanFailed: rng.chance(20))
            let readings = PowerReadings(
                onBattery: rng.chance(2), batteryPercent: rng.int(0...100), thermal: ThermalLevel.allCases[rng.int(0...3)],
                lidClosed: rng.chance(3), sleepDisabled: rng.chance(2), externalDisplayConnected: rng.chance(4))
            let input = PolicyInput(
                now: at(clock), work: summary, power: readings, settings: settings,
                privilege: rng.chance(10) ? .missing : .installed, commands: commands, sleptFor: slept)
            let step = Policy.step(state, input, shutdownIssued: issued)
            let ends = step.effects.filter { $0 == .shutdown || $0 == .sleep }
            for effect in step.effects where [.shutdown, .sleep, .lockScreen].contains(effect) { seen["\(effect)", default: 0] += 1 }
            if step.state.lidAwake == .releasedTimeLimit, state.lidAwake == .holding { timeLimits += 1 }
            #expect(ends.count <= 1)
            let effective = step.effects.reduce(settings) { current, effect in
                if case .saveSettings(let saved) = effect { saved } else { current }
            }

            if let end = ends.first {
                // Only from a countdown, never while anything works, waits, is uncertain or held.
                guard case .countdown = state.shutdown else {
                    Issue.record("end action fired from \(state.shutdown)")
                    return
                }
                #expect(!WorkRule.blocksShutdown(summary, now: input.now, waitingPatience: effective.waitingPatience))
                #expect(step.state.manualHold == nil)
                #expect(end == (effective.endAction == .sleep ? .sleep : .shutdown))
                // Nothing is left held by this app, and the releases come before the action.
                #expect(!step.state.sleepDisabledRequested && !step.state.idleAssertionHeld && !step.state.displayAssertionHeld)
                #expect(step.state.shutdown == .disarmed)
                let index = step.effects.firstIndex(of: end) ?? 0
                #expect(!step.effects[index...].contains { [.setSleepDisabled(true), .holdIdleAssertion(true), .holdDisplayAssertion(true)].contains($0) })
                if end == .shutdown { issued = rng.chance(2) }
            }
            if issued || step.state.endActionSleepAt != nil {
                #expect(!step.state.sleepDisabledRequested && !step.state.idleAssertionHeld && !step.state.displayAssertionHeld)
            }
            if step.state.lidAwake == .releasedTimeLimit || step.state.lidAwake == .off {
                #expect(!step.state.sleepDisabledRequested)
            }
            if let since = step.state.lidHoldSince, effective.lidHoldCapHours > 0 {
                #expect(input.now.timeIntervalSince(since) < TimeInterval(effective.lidHoldCapHours) * 3600)
            }
            if let hold = step.state.manualHold {
                #expect(hold.isActive(at: input.now))
                if let endsAt = hold.endsAt { #expect(endsAt.timeIntervalSince(input.now) <= ManualHoldSpan.durationRange.upperBound) }
            }
            if step.effects.contains(.lockScreen) {
                #expect(step.state.lidAwake == .holding && readings.lidClosed && !readings.externalDisplayConnected)
            }
            #expect(step.state.sleepDisabledRequested == (step.state.lidAwake == .holding))
            #expect(step.state.idleAssertionHeld == (step.state.idleAwake == .holding))
            settings = effective
            state = step.state
        }
    }
    // The sequences do reach every path they check.
    #expect(seen["shutdown", default: 0] > 0 && seen["sleep", default: 0] > 0 && seen["lockScreen", default: 0] > 0, "\(seen)")
    #expect(timeLimits > 0)
}
