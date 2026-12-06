import Foundation

/// Lid-awake switch state as the policy keeps it. It is also what the UI shows.
public enum LidAwakeState: Codable, Equatable, Sendable {
    /// Switch off.
    case off
    /// Switch on but the sudoers rule is missing: nothing is held.
    case needsPermission
    /// Switch on, scope `agents`, no work (and the 60 s tail is over): nothing is held.
    case ready
    /// SleepDisabled requested.
    case holding
    /// Released by the battery guard; `percent` is refreshed every tick while released, nil when
    /// the battery exists but cannot be read.
    case releasedBattery(percent: Int?)
    /// Released by the thermal guard.
    case releasedThermal

    /// Stable identifier used in the status JSON.
    public var code: String {
        switch self {
        case .off: "off"
        case .needsPermission: "needsPermission"
        case .ready: "ready"
        case .holding: "holding"
        case .releasedBattery: "releasedBattery"
        case .releasedThermal: "releasedThermal"
        }
    }

    /// One-line state under the switch label, in the current language.
    public var detail: String { L10n.current.lidAwakeDetail(self) }

    /// The switch is drawn on in every state but `.off`.
    public var switchIsOn: Bool { self != .off }
}

/// SleepDisabled = 1 set by Last Track that it can no longer reset: our ownership flag exists, the
/// value reads 1 and the sudoers rule no longer answers. Whatever the switch says, the Mac cannot
/// sleep until the owner runs the administrator prompt. Nothing automatic ever opens that prompt.
public enum StuckAwake {
    public static var line: String { L10n.current.stuckLine }
    /// Main button: one administrator prompt that resets SleepDisabled and removes the rule.
    public static var resetAction: String { L10n.current.stuckResetAction }
    /// Second choice: the install prompt.
    public static var reinstallAction: String { L10n.current.stuckReinstallAction }
    public static var doctorNote: String { L10n.current.stuckDoctorNote }

    public static func isStuck(privilege: PrivilegeStatus, ownsSleepDisabled: Bool, sleepDisabled: Bool) -> Bool {
        privilege != .installed && ownsSleepDisabled && sleepDisabled
    }
}

/// Why SleepDisabled is not what the lid switch asks, for `lidAwake.problem` in the status. Kept
/// as a value so the sentence is written in the language of whoever reads it.
public enum SleepDisabledProblem: Equatable, Sendable {
    /// `StuckAwake`: our 1 that sudo no longer lets us reset.
    case stuck
    /// A release read back 1 while the 1 is still ours; retried after `retryIn` seconds.
    case releaseDidNotTake(retryIn: Int)
    /// `pmset` failed; retried after `retryIn` seconds.
    case commandFailed(retryIn: Int)

    public var text: String { L10n.current.sleepDisabledProblem(self) }
}

/// Idle-sleep prevention while agents work (correction D): the `PreventUserIdleSystemSleep`
/// assertion, held whenever hold-work is present (plus the 60 s tail) and the setting
/// `keepAwakeWhileWorking` is on, under the same guards as the lid switch. Needs no privilege.
public enum IdleAwakeState: Codable, Equatable, Sendable {
    /// Setting off.
    case off
    /// Setting on, no work (and the 60 s tail is over).
    case ready
    /// Assertion held: idle sleep is prevented.
    case holding
    /// Released by the battery guard; nil when the battery exists but cannot be read.
    case releasedBattery(percent: Int?)
    /// Released by the thermal guard.
    case releasedThermal

    /// Stable identifier used in the status JSON.
    public var code: String {
        switch self {
        case .off: "off"
        case .ready: "ready"
        case .holding: "holding"
        case .releasedBattery: "releasedBattery"
        case .releasedThermal: "releasedThermal"
        }
    }

    /// Line for the status, doctor and the popover footer, in the current language.
    public var detail: String { L10n.current.idleSleepDetail(self) }

    /// The footer line while the assertion is held.
    public static var preventedLine: String { IdleAwakeState.holding.detail }
}

/// Shutdown-when-done state. Never persisted: always `.disarmed` at launch.
public enum ShutdownState: Codable, Equatable, Sendable {
    case disarmed
    /// `workSeen`: work was present at or after arming. `idleSince`: start of the current
    /// continuous no-work stretch after work was seen, nil while work is present.
    case armed(grace: TimeInterval, workSeen: Bool, idleSince: Date?)
    /// Countdown to `endsAt`; `grace` is kept so a cancel-by-work returns to the same arming.
    case countdown(grace: TimeInterval, endsAt: Date)

    public var isArmedOrCounting: Bool { self != .disarmed }
}

/// The whole policy memory between two ticks.
public struct PolicyState: Codable, Equatable, Sendable {
    public var lidAwake: LidAwakeState
    public var idleAwake: IdleAwakeState
    public var shutdown: ShutdownState
    /// Last value sent with `.setSleepDisabled`, so the effect is emitted only on change.
    public var sleepDisabledRequested: Bool
    /// Last value sent with `.holdIdleAssertion`.
    public var idleAssertionHeld: Bool
    /// Last tick at which hold-work was present, for the 60 s tail of both holds.
    public var lastWorkAt: Date?
    /// `now` of the previous step, set at the end of every step. A `now` before it means the
    /// clock went back. Sleep is not told from it: see `PolicyInput.sleptFor`.
    public var lastTickAt: Date?
    /// Last time a lost hold was re-asserted (`.setSleepDisabled(true)` while already requested).
    public var sleepDisabledReassertedAt: Date?
    /// Consecutive steps whose readings had `batteryUnreadable`; 0 once a reading succeeds.
    public var batteryUnreadableTicks: Int

    public init(
        lidAwake: LidAwakeState = .off, shutdown: ShutdownState = .disarmed,
        sleepDisabledRequested: Bool = false, idleAssertionHeld: Bool = false, lastWorkAt: Date? = nil,
        lastTickAt: Date? = nil, sleepDisabledReassertedAt: Date? = nil, batteryUnreadableTicks: Int = 0,
        idleAwake: IdleAwakeState = .ready
    ) {
        self.idleAwake = idleAwake
        self.sleepDisabledReassertedAt = sleepDisabledReassertedAt
        self.batteryUnreadableTicks = batteryUnreadableTicks
        self.lidAwake = lidAwake
        self.shutdown = shutdown
        self.sleepDisabledRequested = sleepDisabledRequested
        self.idleAssertionHeld = idleAssertionHeld
        self.lastWorkAt = lastWorkAt
        self.lastTickAt = lastTickAt
    }

    /// State at launch: nothing held, disarmed. The first step derives `lidAwake` and `idleAwake`
    /// from settings (`.ready` matches the default `keepAwakeWhileWorking`).
    public static let initial = PolicyState()
}

/// Commands from the popover or the control socket.
public enum UserCommand: Codable, Equatable, Sendable {
    /// On: `scope` nil keeps the current scope. Off: the scope goes back to `agents`.
    case setLidAwake(on: Bool, scope: LidAwakeScope?)
    /// `grace` nil uses `Settings.grace`.
    case armShutdown(grace: TimeInterval?)
    case disarmShutdown
    /// Ends a countdown and disarms.
    case cancelCountdown
    /// Correction D: hold the idle-sleep assertion while agents work (setting, persisted).
    case setKeepAwakeWhileWorking(Bool)
}

/// Everything one policy step looks at. No clock or I/O inside the policy: `now` is given.
public struct PolicyInput: Equatable, Sendable {
    public var now: Date
    public var work: SnapshotSummary
    public var power: PowerReadings
    public var settings: Settings
    public var privilege: PrivilegeStatus
    /// Commands received since the previous tick, in arrival order.
    public var commands: [UserCommand]
    /// An ownership flag of ours exists: a SleepDisabled reading 0 while it does was undone by
    /// someone else, and the hold is re-asserted.
    public var ownsSleepDisabled: Bool
    /// Seconds the Mac really slept since the previous tick, from `WallClock.asleepTotal()`. A
    /// tick that was merely slow (its effects can take longer than the gap threshold) adds none.
    public var sleptFor: TimeInterval

    public init(
        now: Date, work: SnapshotSummary, power: PowerReadings, settings: Settings,
        privilege: PrivilegeStatus, commands: [UserCommand] = [], ownsSleepDisabled: Bool = false,
        sleptFor: TimeInterval = 0
    ) {
        self.ownsSleepDisabled = ownsSleepDisabled
        self.sleptFor = sleptFor
        self.now = now
        self.work = work
        self.power = power
        self.settings = settings
        self.privilege = privilege
        self.commands = commands
    }
}

/// What the app must do after a step. The policy never touches the system itself.
public enum PolicyEffect: Equatable, Sendable {
    /// `sudo -n pmset -a disablesleep 1|0`. Emitted only when the requested value changes.
    case setSleepDisabled(Bool)
    /// IOPM `PreventUserIdleSystemSleep` assertion. Emitted only when the held value changes.
    case holdIdleAssertion(Bool)
    /// Run the shutdown tiers (dry-run aware).
    case shutdown
    /// Persist these settings (after `setLidAwake` or `setKeepAwakeWhileWorking`).
    case saveSettings(Settings)
    /// Show the countdown panel and play the sound.
    case countdownStarted(endsAt: Date)
    /// Hide the countdown panel (cancelled by work or by the user).
    case countdownStopped
    /// One English line for the log file. Never transcript contents.
    case log(String)
}

public struct PolicyStep: Equatable, Sendable {
    public var state: PolicyState
    public var effects: [PolicyEffect]

    public init(state: PolicyState, effects: [PolicyEffect] = []) {
        self.state = state
        self.effects = effects
    }
}

/// Work present only because sessions are waiting for the user (no agent at work): display
/// helpers that say how much longer the shutdown waits for them (`Settings.waitingPatience`).
public enum WaitingHold {
    /// Seconds until the last waiting session stops counting as work, nil when none counts.
    public static func secondsLeft(_ summary: SnapshotSummary, now: Date, waitingPatience: TimeInterval) -> Int? {
        summary.waiting
            .map { waitingPatience - now.timeIntervalSince($0.since) }
            .filter { $0 > 0 }
            .max()
            .map { max(0, Int($0.rounded(.up))) }
    }

    /// "12 min", rounded up; "45 s" under a minute.
    public static func remaining(_ seconds: Int) -> String {
        seconds < 60 ? "\(max(0, seconds)) s" : "\((seconds + 59) / 60) min"
    }

    /// "Nobody at work · 1 session waiting (7 min left)".
    public static func headline(waitingSessions: Int, secondsLeft: Int) -> String {
        L10n.current.waitingHoldHeadline(sessions: max(1, waitingSessions), remaining: remaining(secondsLeft))
    }

    /// "armed, holding 7 min more for waiting sessions, then shuts down after 2 min".
    public static func shutdownDetail(grace: TimeInterval, secondsLeft: Int) -> String {
        L10n.current.waitingHoldShutdownDetail(
            remaining: remaining(secondsLeft), grace: ElapsedFormatter.duration(seconds: grace))
    }

    /// The shutdown line while armed and held only by waiting sessions; nil in every other case.
    public static func shutdownDetail(_ state: ShutdownState, agentCount: Int, secondsLeft: Int?) -> String? {
        guard let secondsLeft, let grace = holdingGrace(state, agentCount: agentCount, secondsLeft: secondsLeft) else { return nil }
        return shutdownDetail(grace: grace, secondsLeft: secondsLeft)
    }

    /// The grace of an arming held only by waiting sessions; nil in every other case.
    public static func holdingGrace(_ state: ShutdownState, agentCount: Int, secondsLeft: Int?) -> TimeInterval? {
        guard agentCount == 0, secondsLeft != nil, case .armed(let grace, true, nil) = state else { return nil }
        return grace
    }
}

/// Shutdown switch line, derived from `ShutdownState` and the current time.
public enum ShutdownDisplay: Equatable, Sendable {
    case disarmed
    case waitingForAgent
    case armed(grace: TimeInterval)
    case countdown(secondsLeft: Int)

    public init(_ state: ShutdownState, now: Date) {
        switch state {
        case .disarmed:
            self = .disarmed
        case .armed(let grace, let workSeen, _):
            self = workSeen ? .armed(grace: grace) : .waitingForAgent
        case .countdown(_, let endsAt):
            self = .countdown(secondsLeft: max(0, Int(endsAt.timeIntervalSince(now).rounded(.up))))
        }
    }

    public var code: String {
        switch self {
        case .disarmed: "disarmed"
        case .waitingForAgent: "waitingForAgent"
        case .armed: "armed"
        case .countdown: "countdown"
        }
    }

    /// Line under the switch, in the current language.
    public var detail: String { L10n.current.shutdownDetail(self) }

    public var switchIsOn: Bool { self != .disarmed }
}
