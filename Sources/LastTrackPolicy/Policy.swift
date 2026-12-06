import LastTrackCore
import Foundation

/// The decision state machine. Pure: no clock, no I/O, no globals.
///
/// One step runs its stages in a fixed order: commands, then work, then lid, then idle, then
/// display, then the lock on lid close, then the end action, then notifications. The effects come
/// out in the same order (see `PolicyEffect`).
///
/// - Commands (`input.commands`, in order). `setLidAwake`, `setKeepAwakeWhileWorking` and
///   `setConfig` update a copy of the settings, emit `.saveSettings`, and that copy is used for the
///   rest of the step; lid "on" with a nil scope keeps the scope, "off" resets it to `agents`
///   whatever it carries. `armShutdown(grace, action)` -> `.armed(grace: grace ?? settings.grace,
///   workSeen: <work present now>, idleSince: nil)`; a given action becomes `settings.endAction`
///   (saved) unless a countdown runs, where the selector is locked. `setConfig(endAction)` is refused
///   during a countdown for the same reason. `disarmShutdown` and `cancelCountdown` -> `.disarmed`
///   (+ `.countdownStopped` if a countdown was running). Arming while armed or counting keeps the
///   current state. `startManualHold(span)` resolves the span at `now` (out of range: nothing
///   changes); `stopManualHold` ends it.
/// - Manual hold (F2, memory only): cleared by the step that sees it end. While active it counts as
///   work everywhere: work present, hold-work and what blocks the end action.
/// - Work present = `WorkRule.isWorkPresent(input.work, now:, waitingPatience: settings.waitingPatience)`
///   or the manual hold: what the end action waits for. Hold-work = `WorkRule.isHoldWorkPresent` or
///   the manual hold, its narrower part that may keep the Mac awake (no suspended session, no idle
///   background command, no stalled or uncertain session); `lastWorkAt = now` is recorded when
///   hold-work is present, for the 60 s tail of the holds.
/// - Guards, shared by the holds (`guardRelease`, each hold with its own previous state): battery
///   (on battery and percent < batteryFloor; or a battery that exists but cannot be read for
///   `Tunables.batteryUnreadableTicks` steps in a row, counted in `batteryUnreadableTicks`) and
///   thermal (`isHot`) move to `.releasedBattery(percent)` / `.releasedThermal` and leave only when
///   the guard clears with hysteresis (on AC or percent >= floor + `Tunables.batteryHysteresis`;
///   thermal `hasCooledDown`).
/// - Lid-awake (SleepDisabled only): `.off` when the switch is off; `.releasedTimeLimit` stays until
///   a `setLidAwake(on: true)` restarts the count (an "on" while the switch is already on and not at
///   the limit changes nothing about the count); `.needsPermission` when on and
///   `input.privilege != .installed`; then the guards; otherwise `.holding` when scope is `always`,
///   or hold-work is present, or `now - lastWorkAt < Tunables.lidAwakeTail`, else `.ready`. A hold
///   continuous for `settings.lidHoldCapHours` (0: no limit) since `lidHoldSince` moves to
///   `.releasedTimeLimit` (F3a). `.setSleepDisabled(hold)` is emitted only when hold differs from
///   `sleepDisabledRequested`.
/// - Idle-awake (correction D, the `PreventUserIdleSystemSleep` assertion, no privilege needed):
///   `.off` when `keepAwakeWhileWorking` is off; then the guards; otherwise `.holding` when
///   hold-work is present or within the same tail, else `.ready`. `.holdIdleAssertion(hold)` is
///   emitted only when hold differs from `idleAssertionHeld`. Independent of the lid switch.
/// - Display (F9): `keepDisplayOn`, the lid open, hold-work present or within the tail, and no
///   guard active -> `.holdDisplayAssertion(true)`, emitted only on change.
/// - Lock on lid close (F10): the lid reads closed after a step that read it open (never on the
///   first step), `lockOnLidClose` is on, the lid hold is `.holding` after this step and no external
///   display is connected -> `.lockScreen`.
/// - End action: armed and work present -> `workSeen = true`, `idleSince = nil`; armed, workSeen,
///   no work -> `idleSince = idleSince ?? now`; when `now - idleSince >= grace` ->
///   `.countdown(endsAt: now + Tunables.countdownDuration)` + `.countdownStarted`; countdown and
///   work present -> back to `.armed(workSeen: true, idleSince: nil)` + `.countdownStopped`;
///   countdown reaching `endsAt` -> the release of every hold that is held, then `.shutdown` or, for
///   `settings.endAction == .sleep`, `.sleep`; state `.disarmed` (one-shot). No `.countdownStopped`
///   is emitted at zero: the panel stays up until the Mac goes down. After `.sleep`,
///   `endActionSleepAt` keeps every hold released until the Mac is seen asleep, a command arrives,
///   or `sleepQuietPeriod` passes, so a hold taken on the next tick cannot stop the sleep. The
///   sleep also ends a lid scope of `always` (back to `agents`, saved), so a later wake with the lid
///   closed does not hold the Mac awake again.
/// - Blocked = `WorkRule.blocksShutdown` (work, or an uncertain session, or a blind scan) or the
///   manual hold. While armed with work seen, blocked holds the grace period off (`idleSince = nil`)
///   and cancels a countdown back to armed. Uncertainty never sets `workSeen` and never holds
///   anything awake.
/// - Sleep gaps (correction C). `input.sleptFor` is the time the Mac really slept since the previous
///   step, measured by the app (`WallClock.asleepTotal()`), never the wall-clock gap between two
///   ticks: a tick whose effects took long (a SleepDisabled write has a 15 s deadline) is not a
///   sleep. More than `Tunables.clockGapThreshold` while a grace period runs sets `idleSince = now`,
///   the full grace again; during a countdown it restarts the countdown in full
///   (`endsAt = now + countdownDuration`, `.countdownStarted`). Work present wins over both.
///   `lastTickAt` is `now` of the previous step, updated at the end of every step, disarmed ones
///   included: `now` before it, or a deadline further away than it can be, means the clock went
///   back, re-anchored the same way. The owner therefore never opens the lid onto a countdown with
///   a few seconds left. A clock going back moves the manual hold and `lidHoldSince` back by the
///   same amount, so neither lasts longer than asked; a clock going forward only ends them sooner.
/// - Notifications (F4), emitted whatever the settings say (the app filters them with
///   `NotificationEvent.isEnabled(in:)`), each once: `allAgentsFinished` when no session works or
///   waits any more after a run of work, and nothing is uncertain or blind; `sessionWaiting` once a
///   waiting stretch reaches `Tunables.waitingNotificationDelay` (stretches already past it at the
///   first step are remembered, not posted); `lidHoldReleased` when a lid hold that was holding is
///   released by a guard or the time limit; `endActionCancelled` when a countdown is stopped by an
///   uncertain session or a blind scan.
/// - Lost hold: holding, requested, `power.sleepDisabled` false and `ownsSleepDisabled` -> emit
///   `.setSleepDisabled(true)` again, at most once per `reassertInterval`.
/// - One `.log` line per state change (English, no transcript contents, no session names, no
///   setting values).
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
        let patience = settings.waitingPatience
        let agentWork = WorkRule.isWorkPresent(input.work, now: now, waitingPatience: patience)

        reanchorIfTheClockWentBack(&state, previous: previous, now: now)

        var lidRestarted = false
        for command in input.commands {
            // Only an "on" that finds the switch off, or the time limit reached, starts a new count:
            // an "on" repeated while the hold runs (a script, an agent's next task) must not renew it.
            let restarts = !settings.lidAwake || state.lidAwake == .releasedTimeLimit
            apply(command, agentWork: agentWork, now: now, state: &state, settings: &settings, effects: &effects)
            if case .setLidAwake(true, _) = command, restarts { lidRestarted = true }
        }

        if let hold = state.manualHold, !hold.isActive(at: now) {
            state.manualHold = nil
            effects.append(.log("manual hold: ended"))
        }
        let manuallyHeld = state.manualHold != nil
        let work = agentWork || manuallyHeld
        let holdWork = manuallyHeld || WorkRule.isHoldWorkPresent(input.work, now: now, waitingPatience: patience)
        let blocked = manuallyHeld || WorkRule.blocksShutdown(input.work, now: now, waitingPatience: patience)

        state.batteryUnreadableTicks = input.power.batteryUnreadable ? previous.batteryUnreadableTicks + 1 : 0
        if let last = state.lastWorkAt, last > now { state.lastWorkAt = now }
        if holdWork { state.lastWorkAt = now }

        endSleepQuietPeriod(&state, input: input)

        // The end action's outcome is computed first so the holds can release before it fires,
        // but its effects are appended after theirs.
        var endAction = advanceShutdown(
            state.shutdown, work: work, blocked: blocked, summary: input.work, now: now,
            lastTickAt: previous.lastTickAt, sleptFor: input.sleptFor)
        if endAction.fires {
            if settings.endAction == .sleep {
                endAction.effects = [.sleep, .log("end action: countdown elapsed, going to sleep")]
                state.endActionSleepAt = now
                // The owner asked for the Mac to sleep: a lid hold of scope `always` ends here, or
                // the first wake with the lid closed (a dark wake in a bag) would hold it awake again.
                if settings.lidAwake, settings.lidAwakeScope == .always {
                    settings.lidAwakeScope = .agents
                    effects.append(.saveSettings(settings))
                    effects.append(.log("lid-awake: scope always ended by the end action sleep"))
                }
            } else {
                endAction.effects = [.shutdown, .log("shutdown: countdown elapsed, shutting down")]
            }
        }
        let forbidHold = endAction.fires || shutdownIssued || state.endActionSleepAt != nil

        var notifications: [NotificationEvent] = []
        advanceLid(
            &state, settings: settings, input: input, holdWork: holdWork, forbidHold: forbidHold,
            restarted: lidRestarted, effects: &effects, notifications: &notifications)
        advanceIdle(&state, settings: settings, input: input, holdWork: holdWork, forbidHold: forbidHold, effects: &effects)
        advanceDisplay(
            &state, previous: previous, settings: settings, input: input, holdWork: holdWork, forbidHold: forbidHold,
            effects: &effects)
        lockOnLidClose(&state, previous: previous, settings: settings, input: input, effects: &effects)

        state.shutdown = endAction.state
        effects += endAction.effects
        if let reason = endAction.cancelledBy {
            notifications.append(.endActionCancelled(action: settings.endAction, reason: reason))
        }
        notifications = decideAgentNotifications(&state, previous: previous, input: input) + notifications
        effects += notifications.map(PolicyEffect.notify)
        state.lastTickAt = now

        return PolicyStep(state: state, effects: effects)
    }

    // MARK: Commands

    private static func apply(
        _ command: UserCommand, agentWork: Bool, now: Date, state: inout PolicyState, settings: inout Settings,
        effects: inout [PolicyEffect]
    ) {
        // Commands are new information: the quiet period after the end action `sleep` ends.
        state.endActionSleepAt = nil
        let counting: Bool = if case .countdown = state.shutdown { true } else { false }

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

        case .armShutdown(let requested, let action):
            // A given action becomes the setting, so the selector shows what will happen. The
            // selector is locked while a countdown runs: the countdown keeps the action it shows.
            if let action, action != settings.endAction {
                if counting {
                    effects.append(.log("command: end action \(action.rawValue) refused, countdown running"))
                } else {
                    settings.endAction = action
                    effects.append(.saveSettings(settings))
                    effects.append(.log("command: end action \(action.rawValue)"))
                }
            }
            guard !state.shutdown.isArmedOrCounting else {
                effects.append(.log("command: arm ignored, already armed"))
                return
            }
            var grace = requested ?? settings.grace
            grace = grace.isFinite
                ? min(max(grace, Settings.graceRange.lowerBound), Settings.graceRange.upperBound)
                : settings.grace
            let work = agentWork || (state.manualHold?.isActive(at: now) ?? false)
            state.shutdown = .armed(grace: grace, workSeen: work, idleSince: nil)
            effects.append(
                .log("shutdown: armed, grace \(Int(grace)) s, work \(work ? "present" : "absent"), end action \(settings.endAction.rawValue)"))

        case .startManualHold(let span):
            guard let hold = span.hold(startingAt: now) else {
                effects.append(.log("command: manual hold refused, out of range"))
                return
            }
            state.manualHold = hold
            let length = hold.endsAt.map { "for \(Int($0.timeIntervalSince(now).rounded())) s" } ?? "until turned off"
            effects.append(.log("manual hold: started, \(length)"))

        case .stopManualHold:
            guard state.manualHold != nil else { return }
            state.manualHold = nil
            effects.append(.log("manual hold: stopped by user"))

        case .setConfig(let assignment):
            if assignment.key == .endAction, counting {
                effects.append(.log("command: set endAction refused, countdown running"))
                return
            }
            settings = settings.applying(assignment)
            effects.append(.saveSettings(settings))
            // The key only: a value may be a folder path.
            effects.append(.log("command: set \(assignment.key.rawValue)"))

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

    // MARK: Clock

    /// The clock went back: the manual hold and the lid-hold count move back by the same amount,
    /// so the time each has left (or has run) is what it was at the previous step.
    private static func reanchorIfTheClockWentBack(_ state: inout PolicyState, previous: PolicyState, now: Date) {
        guard let last = previous.lastTickAt, now < last else { return }
        let shift = now.timeIntervalSince(last)
        if var hold = state.manualHold {
            hold.startedAt = hold.startedAt.addingTimeInterval(shift)
            hold.endsAt = hold.endsAt?.addingTimeInterval(shift)
            state.manualHold = hold
        }
        state.lidHoldSince = state.lidHoldSince?.addingTimeInterval(shift)
    }

    /// Longest time after the end action `sleep` during which nothing is held again, unless the
    /// Mac is seen asleep or a command arrives first. `pmset sleepnow` takes a second or two; this
    /// only matters when it failed, and then the holds come back under their usual rules.
    public static let sleepQuietPeriod: TimeInterval = 60

    private static func endSleepQuietPeriod(_ state: inout PolicyState, input: PolicyInput) {
        guard let firedAt = state.endActionSleepAt else { return }
        let elapsed = input.now.timeIntervalSince(firedAt)
        if input.sleptFor > Tunables.clockGapThreshold || elapsed < 0 || elapsed >= sleepQuietPeriod {
            state.endActionSleepAt = nil
        }
    }

    // MARK: Lid

    private static func advanceLid(
        _ state: inout PolicyState, settings: Settings, input: PolicyInput, holdWork: Bool,
        forbidHold: Bool, restarted: Bool, effects: inout [PolicyEffect], notifications: inout [NotificationEvent]
    ) {
        let previous = state.lidAwake
        var next: LidAwakeState

        if !settings.lidAwake {
            next = .off
        } else if previous == .releasedTimeLimit && !restarted {
            // The time limit holds until the owner turns the switch on again.
            next = .releasedTimeLimit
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

        // Nothing may be held into a shutdown (SleepDisabled would survive the reboot) or into the
        // end action `sleep` (`pmset sleepnow` obeys SleepDisabled).
        if forbidHold && next == .holding { next = .ready }

        if next == .holding {
            // `lidHoldSince` is nil unless the hold was already running, or carried over by the app
            // from a run that crashed (`LidHoldRecord`).
            let since = (restarted ? nil : state.lidHoldSince) ?? input.now
            state.lidHoldSince = since
            let cap = TimeInterval(settings.lidHoldCapHours) * 3600
            if settings.lidHoldCapHours > 0, input.now.timeIntervalSince(since) >= cap {
                next = .releasedTimeLimit
            }
        }
        if next != .holding { state.lidHoldSince = nil }

        let hold = next == .holding
        if hold != state.sleepDisabledRequested {
            effects.append(.setSleepDisabled(hold))
            state.sleepDisabledRequested = hold
        }
        reassertLostHold(&state, input: input, holding: hold && previous == .holding, effects: &effects)

        if next.code != previous.code {
            effects.append(.log("lid-awake: \(previous.code) -> \(next.code)\(detail(of: next.guardRelease))"))
        }
        if previous == .holding, let reason = releaseReason(next, settings: settings) {
            notifications.append(.lidHoldReleased(reason))
        }
        state.lidAwake = next
    }

    private static func releaseReason(_ state: LidAwakeState, settings: Settings) -> LidReleaseReason? {
        switch state {
        case .releasedBattery(let percent): .battery(percent: percent)
        case .releasedThermal: .thermal
        case .releasedTimeLimit: .timeLimit(hours: settings.lidHoldCapHours)
        case .off, .needsPermission, .ready, .holding: nil
        }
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

    // MARK: Display

    /// F9: the display stays on while work is present and the lid is open. The guards apply as to
    /// the other holds, with the hysteresis of whichever hold was already released.
    private static func advanceDisplay(
        _ state: inout PolicyState, previous: PolicyState, settings: Settings, input: PolicyInput, holdWork: Bool,
        forbidHold: Bool, effects: inout [PolicyEffect]
    ) {
        let guarded = guardRelease(
            previous: previous.idleAwake.guardRelease ?? previous.lidAwake.guardRelease, settings: settings,
            power: input.power, unreadableTicks: state.batteryUnreadableTicks) != nil
        let hold = settings.keepDisplayOn && !input.power.lidClosed && !guarded && !forbidHold
            && (holdWork || withinTail(state.lastWorkAt, now: input.now))
        if hold != state.displayAssertionHeld {
            effects.append(.holdDisplayAssertion(hold))
            effects.append(.log("display: \(hold ? "held" : "released")"))
            state.displayAssertionHeld = hold
        }
    }

    // MARK: Lock on lid close

    /// F10: a lid closing on this app's lid-closed hold, with nobody on an external display, locks
    /// the screen, so a Mac kept awake in a bag is not left open.
    private static func lockOnLidClose(
        _ state: inout PolicyState, previous: PolicyState, settings: Settings, input: PolicyInput,
        effects: inout [PolicyEffect]
    ) {
        let closed = input.power.lidClosed
        let justClosed = closed && previous.lastTickAt != nil && previous.lidWasClosed != true
        if justClosed, settings.lockOnLidClose, state.lidAwake == .holding, !input.power.externalDisplayConnected {
            effects.append(.lockScreen)
            effects.append(.log("lock: lid closed during the lid-closed hold, locking the screen"))
        }
        state.lidWasClosed = closed ? true : nil
    }

    // MARK: Notifications

    /// "Every agent finished" and "waiting for you". The manual hold is not an agent: it never
    /// starts or ends a run of work.
    private static func decideAgentNotifications(
        _ state: inout PolicyState, previous: PolicyState, input: PolicyInput
    ) -> [NotificationEvent] {
        var events: [NotificationEvent] = []
        var memory = state.notifications
        let summary = input.work

        if summary.workingCount > 0 || !summary.waiting.isEmpty {
            memory.workRunActive = true
        } else if memory.workRunActive, summary.uncertainCount == 0, !summary.scanFailed {
            // An uncertain session or a blind scan may still hide work: not "finished" yet.
            memory.workRunActive = false
            events.append(.allAgentsFinished)
        }

        let waitingIDs = Set(summary.waiting.map(\.sessionID))
        memory.waitingNotified = memory.waitingNotified.filter { waitingIDs.contains($0.key) }
        for waiting in summary.waiting where memory.waitingNotified[waiting.sessionID] != waiting.since {
            guard input.now.timeIntervalSince(waiting.since) >= Tunables.waitingNotificationDelay else { continue }
            memory.waitingNotified[waiting.sessionID] = waiting.since
            // At the first step (a launch) a stretch already past the delay is remembered, not
            // posted: a relaunch does not repeat what the owner was already told.
            if previous.lastTickAt != nil {
                events.append(.sessionWaiting(sessionID: waiting.sessionID, name: nil))
            }
        }

        state.notifications = memory
        return events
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

    // MARK: End action

    private struct EndActionOutcome {
        var state: ShutdownState
        var effects: [PolicyEffect] = []
        /// The countdown reached zero; the caller adds the action itself.
        var fires = false
        /// A countdown stopped by a guard (not by work, not by the owner).
        var cancelledBy: EndActionCancelReason?
    }

    private static func advanceShutdown(
        _ current: ShutdownState, work: Bool, blocked: Bool, summary: SnapshotSummary, now: Date, lastTickAt: Date?,
        sleptFor: TimeInterval
    ) -> EndActionOutcome {
        let clockWentBack = lastTickAt.map { now < $0 } ?? false
        let slept = sleptFor > Tunables.clockGapThreshold

        switch current {
        case .disarmed:
            return EndActionOutcome(state: current)

        case .armed(let grace, let workSeen, let idleSince):
            if work {
                var outcome = EndActionOutcome(state: .armed(grace: grace, workSeen: true, idleSince: nil))
                if !workSeen || idleSince != nil {
                    outcome.effects.append(.log("shutdown: work present, waiting for it to finish"))
                }
                return outcome
            }
            // Armed with no work yet seen: wait for work to start first.
            guard workSeen else { return EndActionOutcome(state: current) }
            // A session that cannot be told idle, or a blind scan: no grace runs meanwhile.
            if blocked {
                var outcome = EndActionOutcome(state: .armed(grace: grace, workSeen: true, idleSince: nil))
                if idleSince != nil {
                    outcome.effects.append(.log("shutdown: session state unknown or scan failed, grace period held off"))
                }
                return outcome
            }

            var outcome = EndActionOutcome(state: current)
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
                var outcome = EndActionOutcome(
                    state: .armed(grace: grace, workSeen: true, idleSince: nil),
                    effects: [.countdownStopped, .log("shutdown: countdown cancelled, \(why)")])
                if !work {
                    outcome.cancelledBy = summary.uncertainCount > 0 ? .uncertainSession : .scanFailed
                }
                return outcome
            }
            let remaining = endsAt.timeIntervalSince(now)
            if clockWentBack || remaining > Tunables.countdownDuration {
                return restartCountdown(grace: grace, now: now, why: "clock went back")
            }
            if slept {
                return restartCountdown(grace: grace, now: now, why: "the Mac slept \(Int(sleptFor)) s")
            }
            if remaining <= 0 {
                return EndActionOutcome(state: .disarmed, fires: true)
            }
            return EndActionOutcome(state: current)
        }
    }

    private static func restartCountdown(grace: TimeInterval, now: Date, why: String) -> EndActionOutcome {
        let endsAt = now.addingTimeInterval(Tunables.countdownDuration)
        return EndActionOutcome(
            state: .countdown(grace: grace, endsAt: endsAt),
            effects: [.countdownStarted(endsAt: endsAt), .log("shutdown: \(why), countdown restarted")])
    }
}

/// Why a hold is released by a guard; the same for every hold.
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
