import LastTrackCore
import LastTrackPolicy
import Foundation
import Testing

// The policy behaviour of features F1 to F11, written against the frozen contracts before it
// exists. Each test is a known issue: it fails on purpose today. The lane that implements the
// behaviour removes the `withKnownIssue` wrapper; a wrapper left around a test that passes fails
// the suite ("known issue was not recorded"), so none can be forgotten.

private let t0 = Date(timeIntervalSince1970: 1_796_524_340)

private let openLid = PowerReadings(onBattery: false, batteryPercent: 90, thermal: .nominal, lidClosed: false, sleepDisabled: false)
private let closedLid = PowerReadings(onBattery: false, batteryPercent: 90, thermal: .nominal, lidClosed: true, sleepDisabled: true)
private let busy = SnapshotSummary(workingCount: 1)
private let nobody = SnapshotSummary(workingCount: 0)

private func input(
    _ seconds: TimeInterval, work: SnapshotSummary = nobody, power: PowerReadings = openLid,
    settings: Settings = Settings(), commands: [UserCommand] = []
) -> PolicyInput {
    PolicyInput(
        now: t0.addingTimeInterval(seconds), work: work, power: power, settings: settings, privilege: .installed,
        commands: commands)
}

private func previous(_ state: PolicyState) -> PolicyState {
    var state = state
    state.lastTickAt = t0.addingTimeInterval(-2)
    return state
}

@Suite struct PendingEndAction {
    /// F1: at zero, the end action `sleep` releases the holds and emits `sleep`, never `shutdown`.
    @Test func sleepAtZeroSleepsInsteadOfShuttingDown() {
        let state = previous(PolicyState(shutdown: .countdown(grace: 120, endsAt: t0)))
        let step = Policy.step(state, input(1, settings: Settings(endAction: .sleep)))
        #expect(!step.effects.contains(.shutdown))
        withKnownIssue("F1: the end action is not applied yet") {
            #expect(step.effects.contains(.sleep))
        }
    }

    /// F1: `--action` on an arm also becomes the setting, so the selector shows one truth.
    @Test func armWithAnActionSavesIt() {
        let step = Policy.step(previous(PolicyState()), input(0, commands: [.armShutdown(grace: nil, action: .sleep)]))
        withKnownIssue("F1: the end action is not applied yet") {
            #expect(step.effects.contains { if case .saveSettings(let s) = $0 { s.endAction == .sleep } else { false } })
        }
    }
}

@Suite struct PendingManualHold {
    /// F2: a manual hold counts as work everywhere: it starts, and keeps the idle hold on with no agent.
    @Test func aManualHoldCountsAsWork() {
        let step = Policy.step(previous(PolicyState()), input(0, commands: [.startManualHold(.untilTurnedOff)]))
        withKnownIssue("F2: the manual hold is not applied yet") {
            #expect(step.state.manualHold == ManualHold(startedAt: t0, endsAt: nil))
            #expect(step.state.idleAssertionHeld)
        }
    }

    /// F2: `stopManualHold` ends it; a timed hold ends by itself.
    @Test func aManualHoldEnds() {
        let running = previous(PolicyState(manualHold: ManualHold(startedAt: t0 - 3600, endsAt: t0 - 1)))
        let expired = Policy.step(running, input(0))
        withKnownIssue("F2: the manual hold is not applied yet") {
            #expect(expired.state.manualHold == nil)
        }
        let open = previous(PolicyState(manualHold: ManualHold(startedAt: t0 - 60, endsAt: nil)))
        let stopped = Policy.step(open, input(0, commands: [.stopManualHold]))
        withKnownIssue("F2: the manual hold is not applied yet") {
            #expect(stopped.state.manualHold == nil)
        }
    }
}

@Suite struct PendingLidLimit {
    /// F3a: a continuous lid-closed hold past `lidHoldCapHours` is released, the switch stays on.
    @Test func theLidHoldIsReleasedAtTheTimeLimit() {
        let state = previous(PolicyState(lidAwake: .holding, sleepDisabledRequested: true, lidHoldSince: t0 - 13 * 3600))
        let step = Policy.step(state, input(0, work: busy, power: closedLid, settings: Settings(lidAwake: true)))
        withKnownIssue("F3a: the time limit is not applied yet") {
            #expect(step.state.lidAwake == .releasedTimeLimit)
            #expect(step.effects.contains(.setSleepDisabled(false)))
            #expect(step.effects.contains(.notify(.lidHoldReleased(.timeLimit(hours: 12)))))
        }
    }
}

@Suite struct PendingNotifications {
    /// F4: the run of work ends: "every agent is done", once.
    @Test func everyAgentDoneIsPostedOnce() {
        let state = previous(PolicyState(lastWorkAt: t0 - 90, notifications: NotificationMemory(workRunActive: true)))
        let step = Policy.step(state, input(0))
        withKnownIssue("F4: notifications are not decided yet") {
            #expect(step.effects.contains(.notify(.allAgentsFinished)))
            #expect(step.state.notifications.workRunActive == false)
        }
    }

    /// F4: a session waiting 30 s posts "waiting for you", once per waiting stretch.
    @Test func aWaitingSessionIsPostedAfterThirtySeconds() {
        let waiting = SnapshotSummary(workingCount: 0, waiting: [WaitingSession(sessionID: "s1", since: t0 - 31)])
        let step = Policy.step(previous(PolicyState()), input(0, work: waiting))
        withKnownIssue("F4: notifications are not decided yet") {
            #expect(step.effects.contains(.notify(.sessionWaiting(sessionID: "s1", name: nil))))
            #expect(step.state.notifications.waitingNotified["s1"] == t0 - 31)
        }
    }
}

@Suite struct PendingDisplayAndLock {
    /// F9: work present, lid open, `keepDisplayOn`: the display assertion is held.
    @Test func theDisplayIsKeptOnWhileWorking() {
        let step = Policy.step(previous(PolicyState()), input(0, work: busy, settings: Settings(keepDisplayOn: true)))
        withKnownIssue("F9: the display hold is not applied yet") {
            #expect(step.effects.contains(.holdDisplayAssertion(true)))
            #expect(step.state.displayAssertionHeld)
        }
    }

    /// F10: the lid closes during this app's lid-closed hold with no external display: lock.
    @Test func closingTheLidDuringTheHoldLocks() {
        let state = previous(PolicyState(lidAwake: .holding, sleepDisabledRequested: true, lidWasClosed: false))
        let step = Policy.step(state, input(0, work: busy, power: closedLid, settings: Settings(lidAwake: true)))
        withKnownIssue("F10: the lock on lid close is not applied yet") {
            #expect(step.effects.contains(.lockScreen))
            #expect(step.state.lidWasClosed == true)
        }
    }
}

@Suite struct PendingConfig {
    /// F11: a validated assignment is applied and saved, taking effect on this tick.
    @Test func setConfigSavesTheSetting() throws {
        let assignment = try ConfigAssignment(.grace, .number(300))
        let step = Policy.step(previous(PolicyState()), input(0, commands: [.setConfig(assignment)]))
        withKnownIssue("F11: setConfig is not applied yet") {
            #expect(step.effects.contains { if case .saveSettings(let s) = $0 { s.grace == 300 } else { false } })
        }
    }
}
