import LastTrackCore
import Foundation

/// The decision state machine. Pure: no clock, no I/O, no globals.
///
/// One step runs five stages in a fixed order: commands, then work, then lid, then idle, then
/// shutdown.
///
/// - Commands (`input.commands`, in order). `setLidAwake` and `setKeepAwakeWhileWorking` update a
///   copy of the settings, emit `.saveSettings`, and that copy is used for the rest of the step;
///   lid "on" with a nil scope keeps the scope, "off" resets it to `agents` whatever it carries.
///   `armShutdown(grace)` -> `.armed(grace: grace ?? settings.grace, workSeen: <work present now>,
///   idleSince: nil)`; `disarmShutdown` and `cancelCountdown` -> `.disarmed` (+ `.countdownStopped`
///   if a countdown was running). Arming while armed or counting keeps the current state.
/// - Work present = `WorkRule.isWorkPresent(input.work, now:, waitingPatience: settings.waitingPatience)`:
///   what the shutdown waits for. Hold-work = `WorkRule.isHoldWorkPresent`, its narrower part that
///   may keep the Mac awake (no suspended session, no idle background command); `lastWorkAt = now`
///   is recorded when hold-work is present, for the 60 s tail of both holds.
/// - Guards, shared by both holds (`guardRelease`, each hold with its own previous state): battery
///   (on battery and percent < batteryFloor; or a battery that exists but cannot be read for
///   `Tunables.batteryUnreadableTicks` steps in a row, counted in `batteryUnreadableTicks`) and
///   thermal (`isHot`) move to `.releasedBattery(percent)` / `.releasedThermal` and leave only when
///   the guard clears with hysteresis (on AC or percent >= floor + `Tunables.batteryHysteresis`;
///   thermal `hasCooledDown`).
/// - Lid-awake (SleepDisabled only): `.off` when the switch is off; `.needsPermission` when on and
///   `input.privilege != .installed`; then the guards; otherwise `.holding` when scope is `always`,
///   or hold-work is present, or `now - lastWorkAt < Tunables.lidAwakeTail`, else `.ready`.
///   `.setSleepDisabled(hold)` is emitted only when hold differs from `sleepDisabledRequested`.
/// - Idle-awake (correction D, the `PreventUserIdleSystemSleep` assertion, no privilege needed):
///   `.off` when `keepAwakeWhileWorking` is off; then the guards; otherwise `.holding` when
///   hold-work is present or within the same tail, else `.ready`. `.holdIdleAssertion(hold)` is
///   emitted only when hold differs from `idleAssertionHeld`. Independent of the lid switch.
/// - Shutdown: armed and work present -> `workSeen = true`, `idleSince = nil`; armed, workSeen,
///   no work -> `idleSince = idleSince ?? now`; when `now - idleSince >= grace` ->
///   `.countdown(endsAt: now + Tunables.countdownDuration)` + `.countdownStarted`; countdown and
///   work present -> back to `.armed(workSeen: true, idleSince: nil)` + `.countdownStopped`;
///   countdown reaching `endsAt` -> `.setSleepDisabled(false)` and `.holdIdleAssertion(false)` if
///   held, then `.shutdown`, state `.disarmed`. No `.countdownStopped` is emitted at zero: the
///   panel stays up until the Mac goes down.
/// - Blocked = `WorkRule.blocksShutdown` (work, or an uncertain session, or a blind scan). While
///   armed with work seen, blocked holds the grace period off (`idleSince = nil`) and cancels a
///   countdown back to armed. It never sets `workSeen` and never holds anything awake.
/// - Sleep gaps (correction C). `input.sleptFor` is the time the Mac really slept since the previous
///   step, measured by the app (`WallClock.asleepTotal()`), never the wall-clock gap between two
///   ticks: a tick whose effects took long (a SleepDisabled write has a 15 s deadline) is not a
///   sleep. More than `Tunables.clockGapThreshold` while a grace period runs sets `idleSince = now`,
///   the full grace again; during a countdown it restarts the countdown in full
///   (`endsAt = now + countdownDuration`, `.countdownStarted`). Work present wins over both.
///   `lastTickAt` is `now` of the previous step, updated at the end of every step, disarmed ones
///   included: `now` before it, or a deadline further away than it can be, means the clock went
///   back, re-anchored the same way. The owner therefore never opens the lid onto a countdown with
///   a few seconds left.
/// - Lost hold: holding, requested, `power.sleepDisabled` false and `ownsSleepDisabled` -> emit
///   `.setSleepDisabled(true)` again, at most once per `reassertInterval`.
/// - One `.log` line per state change (English, no transcript contents).
///
/// After a `.shutdown` effect the state is disarmed and nothing in `PolicyState` remembers the
/// shutdown, so a later step with work present (or scope `always`) would hold again while the
/// shutdown tiers are still running. The app must therefore call `step(_:_:shutdownIssued: true)`
/// from the moment it executes a real shutdown until it exits.
///
/// Same input, same output: the app's correctness rests on this being deterministic.
public enum Policy {
    public static func step(_ previous: PolicyState, _ input: PolicyInput) -> PolicyStep {
        step(previous, input, shutdownIssued: false)
    }

    /// `shutdownIssued`: the app has executed a real `.shutdown`. Nothing is held then, whatever the
    /// switches say, because SleepDisabled would survive the reboot and the assertion would block
    /// the follow-up sleep; everything else is unchanged.
    public static func step(_ previous: PolicyState, _ input: PolicyInput, shutdownIssued: Bool) -> PolicyStep {
        let now = input.now
        var state = previous
        var settings = input.settings.clamped()
        var effects: [PolicyEffect] = []
        let work = WorkRule.isWorkPresent(input.work, now: now, waitingPatience: settings.waitingPatience)
        let holdWork = WorkRule.isHoldWorkPresent(input.work, now: now, waitingPatience: settings.waitingPatience)

        for command in input.commands {
            apply(command, work: work, state: &state, settings: &settings, effects: &effects)
        }

        state.batteryUnreadableTicks = input.power.batteryUnreadable ? previous.batteryUnreadableTicks + 1 : 0
        if let last = state.lastWorkAt, last > now { state.lastWorkAt = now }
        if holdWork { state.lastWorkAt = now }

        // The shutdown outcome is computed first so the holds can release before a shutdown,
        // but its effects are appended after theirs.
        let blocked = WorkRule.blocksShutdown(input.work, now: now, waitingPatience: settings.waitingPatience)
        var shutdown = advanceShutdown(
            state.shutdown, work: work, blocked: blocked, now: now, lastTickAt: previous.lastTickAt,
            sleptFor: input.sleptFor)
        if shutdown.fires, settings.endAction == .sleep {
            // F1 is not applied yet: the end action `sleep` must never shut the Mac down. The
            // holds still release (never stuck awake); nothing is sent. See PendingPolicyTests.
            shutdown.effects = shutdown.effects.map {
                $0 == .shutdown ? .log("end action: sleep not handled yet, nothing sent") : $0
            }
        }
        let forbidHold = shutdown.fires || shutdownIssued
        advanceLid(&state, settings: settings, input: input, holdWork: holdWork, forbidHold: forbidHold, effects: &effects)
        advanceIdle(&state, settings: settings, input: input, holdWork: holdWork, forbidHold: forbidHold, effects: &effects)
        state.shutdown = shutdown.state
        effects += shutdown.effects
        state.lastTickAt = now

        return PolicyStep(state: state, effects: effects)
    }

    // MARK: Commands

    private static func apply(
        _ command: UserCommand, work: Bool, state: inout PolicyState, settings: inout Settings,
        effects: inout [PolicyEffect]
    ) {
        switch command {
        case .setLidAwake(let on, let scope):
            settings.lidAwake = on
            if !on {
                // A scope of `always` ends with the "on" that asked for it: a later plain "on"
                // (popover, or a socket client without a scope) must not hold for ever.
                settings.lidAwakeScope = .agents
            } else if let scope {
                settings.lidAwakeScope = scope
            }
            effects.append(.saveSettings(settings))
            effects.append(.log("command: lid-awake \(on ? "on" : "off"), scope \(settings.lidAwakeScope.rawValue)"))

        case .setKeepAwakeWhileWorking(let on):
            settings.keepAwakeWhileWorking = on
            effects.append(.saveSettings(settings))
            effects.append(.log("command: keep awake while working \(on ? "on" : "off")"))

        case .armShutdown(let requested, _):
            // The action (F1) is not applied yet: see PendingPolicyTests.
            guard !state.shutdown.isArmedOrCounting else {
                effects.append(.log("command: arm ignored, already armed"))
                return
            }
            var grace = requested ?? settings.grace
            grace = grace.isFinite
                ? min(max(grace, Settings.graceRange.lowerBound), Settings.graceRange.upperBound)
                : settings.grace
            state.shutdown = .armed(grace: grace, workSeen: work, idleSince: nil)
            effects.append(
                .log("shutdown: armed, grace \(Int(grace)) s, work \(work ? "present" : "absent")"))

        case .startManualHold, .stopManualHold, .setConfig:
            // F2 and F11 are not applied yet: see PendingPolicyTests.
            effects.append(.log("command: \(command.logName) not handled yet"))

        case .disarmShutdown, .cancelCountdown:
            switch state.shutdown {
            case .disarmed:
                return
            case .armed:
                state.shutdown = .disarmed
                effects.append(.log("shutdown: disarmed by user"))
            case .countdown:
                state.shutdown = .disarmed
                effects.append(.countdownStopped)
                effects.append(.log("shutdown: countdown cancelled by user"))
            }
        }
    }

    // MARK: Lid

    private static func advanceLid(
        _ state: inout PolicyState, settings: Settings, input: PolicyInput, holdWork: Bool,
        forbidHold: Bool, effects: inout [PolicyEffect]
    ) {
        let previous = state.lidAwake
        var next: LidAwakeState

        if !settings.lidAwake {
            next = .off
        } else if input.privilege != .installed {
            next = .needsPermission
        } else if let released = guardRelease(
            previous: previous.guardRelease, settings: settings, power: input.power,
            unreadableTicks: state.batteryUnreadableTicks
        ) {
            next = released.lid
        } else if settings.lidAwakeScope == .always || holdWork || withinTail(state.lastWorkAt, now: input.now) {
            next = .holding
        } else {
            next = .ready
        }

        // Nothing may be held into a shutdown (SleepDisabled would survive the reboot).
        if forbidHold && next == .holding { next = .ready }

        let hold = next == .holding
        if hold != state.sleepDisabledRequested {
            effects.append(.setSleepDisabled(hold))
            state.sleepDisabledRequested = hold
        }
        reassertLostHold(&state, input: input, holding: hold && previous == .holding, effects: &effects)

        if next.code != previous.code {
            effects.append(.log("lid-awake: \(previous.code) -> \(next.code)\(detail(of: next.guardRelease))"))
        }
        state.lidAwake = next
    }

    /// Holding, requested, yet SleepDisabled reads 0 while our flag is still there: someone undid
    /// it (an old watchdog, a manual pmset). Ask again, at most once per `reassertInterval`.
    private static func reassertLostHold(
        _ state: inout PolicyState, input: PolicyInput, holding: Bool, effects: inout [PolicyEffect]
    ) {
        guard holding, state.sleepDisabledRequested, !input.power.sleepDisabled, input.ownsSleepDisabled else { return }
        if let last = state.sleepDisabledReassertedAt, last <= input.now,
           input.now.timeIntervalSince(last) < reassertInterval {
            return
        }
        state.sleepDisabledReassertedAt = input.now
        effects.append(.setSleepDisabled(true))
        effects.append(.log("lid-awake: SleepDisabled reads 0 while holding, asked again"))
    }

    /// Shortest spacing between two re-assertions of a lost hold.
    public static let reassertInterval: TimeInterval = 30

    // MARK: Idle

    /// Correction D: Claude Code's own caffeinate does not cover a session that only waits on
    /// background agents, so the idle-sleep assertion follows hold-work, whatever the lid switch says.
    private static func advanceIdle(
        _ state: inout PolicyState, settings: Settings, input: PolicyInput, holdWork: Bool,
        forbidHold: Bool, effects: inout [PolicyEffect]
    ) {
        let previous = state.idleAwake
        var next: IdleAwakeState

        if !settings.keepAwakeWhileWorking {
            next = .off
        } else if let released = guardRelease(
            previous: previous.guardRelease, settings: settings, power: input.power,
            unreadableTicks: state.batteryUnreadableTicks
        ) {
            next = released.idle
        } else if holdWork || withinTail(state.lastWorkAt, now: input.now) {
            next = .holding
        } else {
            next = .ready
        }

        // An assertion held into a shutdown would keep the follow-up from putting the Mac to sleep.
        if forbidHold && next == .holding { next = .ready }

        let hold = next == .holding
        if hold != state.idleAssertionHeld {
            effects.append(.holdIdleAssertion(hold))
            state.idleAssertionHeld = hold
        }
        if next.code != previous.code {
            effects.append(.log("idle-awake: \(previous.code) -> \(next.code)\(detail(of: next.guardRelease))"))
        }
        state.idleAwake = next
    }

    // MARK: Guards

    private static func withinTail(_ lastWorkAt: Date?, now: Date) -> Bool {
        guard let lastWorkAt else { return false }
        return now.timeIntervalSince(lastWorkAt) < Tunables.lidAwakeTail
    }

    private static func detail(of release: GuardRelease?) -> String {
        if case .battery(let percent) = release {
            return percent.map { " (battery \($0) %)" } ?? " (battery unreadable)"
        }
        return ""
    }

    /// The guard to show, or nil when no guard is active. A guard that was already releasing
    /// (`previous`) needs its hysteresis to clear; thermal hysteresis is the hot/cool split itself.
    /// A battery that exists but cannot be read for `Tunables.batteryUnreadableTicks` steps in a
    /// row counts as low: nothing proves the charge is above the floor.
    private static func guardRelease(
        previous: GuardRelease?, settings: Settings, power: PowerReadings, unreadableTicks: Int
    ) -> GuardRelease? {
        let unreadable = power.batteryUnreadable && unreadableTicks >= Tunables.batteryUnreadableTicks
        var batteryRelease: GuardRelease?
        if unreadable {
            batteryRelease = .battery(percent: nil)
        } else if case .battery(let shown) = previous {
            if power.onBattery {
                if let percent = power.batteryPercent {
                    if percent < settings.batteryFloor + Tunables.batteryHysteresis {
                        batteryRelease = .battery(percent: percent)
                    }
                } else {
                    // Cannot prove the charge recovered: stay released.
                    batteryRelease = .battery(percent: shown)
                }
            }
        } else if power.onBattery, let percent = power.batteryPercent, percent < settings.batteryFloor {
            batteryRelease = .battery(percent: percent)
        }

        let thermalRelease: GuardRelease? = power.thermal.isHot ? .thermal : nil

        switch (batteryRelease, thermalRelease) {
        case (let battery?, let thermal?):
            // Keep the reason already shown so the label does not flap.
            return previous == .thermal ? thermal : battery
        case (let battery?, nil): return battery
        case (nil, let thermal?): return thermal
        case (nil, nil): return nil
        }
    }

    // MARK: Shutdown

    private struct ShutdownOutcome {
        var state: ShutdownState
        var effects: [PolicyEffect] = []
        var fires = false
    }

    private static func advanceShutdown(
        _ current: ShutdownState, work: Bool, blocked: Bool, now: Date, lastTickAt: Date?, sleptFor: TimeInterval
    ) -> ShutdownOutcome {
        let clockWentBack = lastTickAt.map { now < $0 } ?? false
        let slept = sleptFor > Tunables.clockGapThreshold

        switch current {
        case .disarmed:
            return ShutdownOutcome(state: current)

        case .armed(let grace, let workSeen, let idleSince):
            if work {
                var outcome = ShutdownOutcome(state: .armed(grace: grace, workSeen: true, idleSince: nil))
                if !workSeen || idleSince != nil {
                    outcome.effects.append(.log("shutdown: work present, waiting for it to finish"))
                }
                return outcome
            }
            // Armed with no work yet seen: wait for work to start first.
            guard workSeen else { return ShutdownOutcome(state: current) }
            // A session that cannot be told idle, or a blind scan: no grace runs meanwhile.
            if blocked {
                var outcome = ShutdownOutcome(state: .armed(grace: grace, workSeen: true, idleSince: nil))
                if idleSince != nil {
                    outcome.effects.append(.log("shutdown: session state unknown or scan failed, grace period held off"))
                }
                return outcome
            }

            var outcome = ShutdownOutcome(state: current)
            var idle = idleSince ?? now
            if let idleSince, idleSince > now || clockWentBack {
                idle = now
                outcome.effects.append(.log("shutdown: clock went back, grace period restarted"))
            } else if idleSince != nil, slept {
                idle = now
                outcome.effects.append(.log("shutdown: the Mac slept \(Int(sleptFor)) s, grace period restarted"))
            } else if idleSince == nil {
                outcome.effects.append(.log("shutdown: no work, grace period started"))
            }

            if now.timeIntervalSince(idle) >= grace {
                let endsAt = now.addingTimeInterval(Tunables.countdownDuration)
                outcome.state = .countdown(grace: grace, endsAt: endsAt)
                outcome.effects.append(.countdownStarted(endsAt: endsAt))
                outcome.effects.append(.log("shutdown: countdown started"))
            } else {
                outcome.state = .armed(grace: grace, workSeen: true, idleSince: idle)
            }
            return outcome

        case .countdown(let grace, let endsAt):
            if work || blocked {
                let why = work ? "work resumed" : "session state unknown or scan failed"
                return ShutdownOutcome(
                    state: .armed(grace: grace, workSeen: true, idleSince: nil),
                    effects: [.countdownStopped, .log("shutdown: countdown cancelled, \(why)")])
            }
            let remaining = endsAt.timeIntervalSince(now)
            if clockWentBack || remaining > Tunables.countdownDuration {
                return restartCountdown(grace: grace, now: now, why: "clock went back")
            }
            if slept {
                return restartCountdown(grace: grace, now: now, why: "the Mac slept \(Int(sleptFor)) s")
            }
            if remaining <= 0 {
                return ShutdownOutcome(
                    state: .disarmed,
                    effects: [.shutdown, .log("shutdown: countdown elapsed, shutting down")],
                    fires: true)
            }
            return ShutdownOutcome(state: current)
        }
    }

    private static func restartCountdown(grace: TimeInterval, now: Date, why: String) -> ShutdownOutcome {
        let endsAt = now.addingTimeInterval(Tunables.countdownDuration)
        return ShutdownOutcome(
            state: .countdown(grace: grace, endsAt: endsAt),
            effects: [.countdownStarted(endsAt: endsAt), .log("shutdown: \(why), countdown restarted")])
    }
}

/// Why a hold is released by a guard; the same for both holds.
private enum GuardRelease: Equatable {
    case battery(percent: Int?)
    case thermal

    var lid: LidAwakeState {
        switch self {
        case .battery(let percent): .releasedBattery(percent: percent)
        case .thermal: .releasedThermal
        }
    }

    var idle: IdleAwakeState {
        switch self {
        case .battery(let percent): .releasedBattery(percent: percent)
        case .thermal: .releasedThermal
        }
    }
}

extension LidAwakeState {
    fileprivate var guardRelease: GuardRelease? {
        switch self {
        case .releasedBattery(let percent): .battery(percent: percent)
        case .releasedThermal: .thermal
        case .off, .needsPermission, .ready, .holding, .releasedTimeLimit: nil
        }
    }
}

extension IdleAwakeState {
    fileprivate var guardRelease: GuardRelease? {
        switch self {
        case .releasedBattery(let percent): .battery(percent: percent)
        case .releasedThermal: .thermal
        case .off, .ready, .holding: nil
        }
    }
}

extension UserCommand {
    /// The command's name for a log line; never a value that could carry a path or a name.
    fileprivate var logName: String {
        switch self {
        case .setLidAwake: "lid-awake"
        case .armShutdown: "arm"
        case .disarmShutdown: "disarm"
        case .cancelCountdown: "cancel countdown"
        case .setKeepAwakeWhileWorking: "keep awake while working"
        case .startManualHold: "start manual hold"
        case .stopManualHold: "stop manual hold"
        case .setConfig(let assignment): "set \(assignment.key.rawValue)"
        }
    }
}
