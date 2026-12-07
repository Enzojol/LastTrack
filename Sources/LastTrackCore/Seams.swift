import Foundation

// MARK: Processes

/// One row of the process table.
public struct ProcessEntry: Codable, Equatable, Sendable {
    public var pid: Int32
    public var parentPID: Int32
    /// Full command line, arguments joined by spaces; the short process name for a process
    /// outside the roots given to `ProcessInspecting.listProcesses(argumentsUnder:)`.
    public var commandLine: String

    public init(pid: Int32, parentPID: Int32, commandLine: String) {
        self.pid = pid
        self.parentPID = parentPID
        self.commandLine = commandLine
    }
}

extension ProcessEntry {
    /// `roots` and every process below one of them in `table`, following parent links down.
    /// Cycles in a stale table cannot loop.
    public static func subtrees(of roots: Set<Int32>, in table: [ProcessEntry]) -> Set<Int32> {
        guard !roots.isEmpty else { return [] }
        var children: [Int32: [Int32]] = [:]
        for process in table where process.pid != process.parentPID {
            children[process.parentPID, default: []].append(process.pid)
        }
        var found = Set<Int32>()
        var pending = Array(roots)
        while let pid = pending.popLast() {
            guard found.insert(pid).inserted else { continue }
            pending += children[pid] ?? []
        }
        return found
    }

    /// The short name a process outside the roots is listed under: the last path component of
    /// its first word.
    public var shortName: ProcessEntry {
        let first = commandLine.split(separator: " ", maxSplits: 1).first.map(String.init) ?? commandLine
        return ProcessEntry(pid: pid, parentPID: parentPID, commandLine: (first as NSString).lastPathComponent)
    }
}

/// Process queries the scanner needs. Production: `kill(pid, 0)`, libproc/sysctl.
public protocol ProcessInspecting: Sendable {
    func isAlive(pid: Int32) -> Bool
    /// Alive, a Claude Code binary, and (when given) started at `procStart`
    /// (the session file's `ps lstart` string), which rules out pid reuse.
    func isClaude(pid: Int32, procStart: String?) -> Bool
    /// Every process of the current user with pid and parent pid. The full command line is read
    /// only for `roots` and the processes below them (the scanner passes the live session pids,
    /// whose shells it counts); any other process is listed under its short name. Reading argv
    /// for every process cost one sysctl each, about 500 per tick, most of the app's idle CPU.
    func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry]
    /// Stopped by a signal (SIGSTOP, SIGTSTP, ^Z): it cannot progress until SIGCONT.
    func isStopped(pid: Int32) -> Bool
    /// User plus system CPU seconds the process has used so far (no root); nil when unreadable.
    func cpuTime(pid: Int32) -> TimeInterval?

    // Same-user process information, no privilege, read on demand for a few processes only. Each
    // has a default answering nil (unknown), so a fake that does not care need not implement it.

    /// The full argument vector of one process (`KERN_PROCARGS2`); nil when unreadable.
    func arguments(pid: Int32) -> [String]?
    /// One variable of a process's environment (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`); nil when unset
    /// or unreadable. Only the named variable is kept, never the rest of the environment.
    func environmentValue(_ name: String, pid: Int32) -> String?
    /// When the process started (kernel start time); nil when unreadable.
    func startTime(pid: Int32) -> Date?
    /// The process's current directory; nil when unreadable.
    func workingDirectory(pid: Int32) -> String?
    /// Paths of the regular files the process has open (Codex keeps its rollout file open while
    /// the session lives); nil when they cannot be listed.
    func openFiles(pid: Int32) -> [String]?
}

extension ProcessInspecting {
    public func openFiles(pid: Int32) -> [String]? { nil }
    public func arguments(pid: Int32) -> [String]? { nil }
    public func environmentValue(_ name: String, pid: Int32) -> String? { nil }
    public func startTime(pid: Int32) -> Date? { nil }
    public func workingDirectory(pid: Int32) -> String? { nil }
}

/// Test double: answers from fixed sets.
public struct FakeProcessInspector: ProcessInspecting {
    public var alive: Set<Int32>
    public var claude: Set<Int32>
    public var processes: [ProcessEntry]
    public var stopped: Set<Int32>
    /// CPU seconds per pid; a pid missing here reads as unknown.
    public var cpu: [Int32: TimeInterval]
    /// Argument vectors, environments, start times and working directories per pid; a pid missing
    /// here reads as unknown.
    public var argv: [Int32: [String]]
    public var environment: [Int32: [String: String]]
    public var startTimes: [Int32: Date]
    public var workingDirectories: [Int32: String]
    /// Open file paths per pid; a pid missing here reads as unknown.
    public var openFilePaths: [Int32: [String]] = [:]

    /// `claude` defaults to `alive`.
    public init(
        alive: Set<Int32> = [], claude: Set<Int32>? = nil, processes: [ProcessEntry] = [], stopped: Set<Int32> = [],
        cpu: [Int32: TimeInterval] = [:], argv: [Int32: [String]] = [:], environment: [Int32: [String: String]] = [:],
        startTimes: [Int32: Date] = [:], workingDirectories: [Int32: String] = [:]
    ) {
        self.argv = argv
        self.environment = environment
        self.startTimes = startTimes
        self.workingDirectories = workingDirectories
        self.alive = alive
        self.claude = claude ?? alive
        self.processes = processes
        self.stopped = stopped
        self.cpu = cpu
    }

    public func isAlive(pid: Int32) -> Bool { alive.contains(pid) }
    public func isClaude(pid: Int32, procStart: String?) -> Bool { alive.contains(pid) && claude.contains(pid) }
    /// Same contract as production: command lines outside the subtrees of `roots` are cut to
    /// their short name, so a scanner asking for the wrong roots loses its shells in tests too.
    public func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        let kept = ProcessEntry.subtrees(of: roots, in: processes)
        return processes.map { kept.contains($0.pid) ? $0 : $0.shortName }
    }
    public func isStopped(pid: Int32) -> Bool { alive.contains(pid) && stopped.contains(pid) }
    public func cpuTime(pid: Int32) -> TimeInterval? { cpu[pid] }
    public func arguments(pid: Int32) -> [String]? { alive.contains(pid) ? argv[pid] : nil }
    public func environmentValue(_ name: String, pid: Int32) -> String? { alive.contains(pid) ? environment[pid]?[name] : nil }
    public func startTime(pid: Int32) -> Date? { alive.contains(pid) ? startTimes[pid] : nil }
    public func workingDirectory(pid: Int32) -> String? { alive.contains(pid) ? workingDirectories[pid] : nil }
    public func openFiles(pid: Int32) -> [String]? { alive.contains(pid) ? openFilePaths[pid] : nil }
}

// MARK: Clock

/// Wall-clock time, injected so ticks and elapsed times are testable.
/// (Named to avoid Swift's own `Clock` protocol.)
public protocol WallClock: Sendable {
    func now() -> Date
    /// Seconds the Mac has spent asleep since boot. Only its growth between two readings means
    /// anything: it grows while the Mac sleeps and never while it is awake, however slow a tick.
    func asleepTotal() -> TimeInterval
}

public struct SystemWallClock: WallClock {
    public init() {}
    public func now() -> Date { Date() }

    /// `mach_continuous_time` keeps counting during sleep, `mach_absolute_time` does not.
    public func asleepTotal() -> TimeInterval {
        let continuous = mach_continuous_time()
        let absolute = mach_absolute_time()
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = continuous > absolute ? continuous - absolute : 0
        return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }
}

public final class ManualWallClock: WallClock {
    private let current: Locked<(now: Date, asleep: TimeInterval)>

    public init(_ start: Date) { current = Locked((start, 0)) }

    public func now() -> Date { current.withLock { $0.now } }
    public func asleepTotal() -> TimeInterval { current.withLock { $0.asleep } }
    public func set(_ date: Date) { current.withLock { $0.now = date } }
    /// Time passing with the Mac awake.
    public func advance(by seconds: TimeInterval) { current.withLock { $0.now += seconds } }
    /// The Mac sleeping for `seconds`: the wall clock and the asleep total both move.
    public func sleep(for seconds: TimeInterval) {
        current.withLock {
            $0.now += seconds
            $0.asleep += seconds
        }
    }
}

// MARK: Logging

/// One English line per call. Dry-run implementations log here instead of acting.
public protocol EventLogging: Sendable {
    func log(_ line: String)
}

public final class MemoryEventLog: EventLogging {
    private let storage = Locked<[String]>([])

    public init() {}

    public func log(_ line: String) { storage.withLock { $0.append(line) } }
    public var lines: [String] { storage.withLock { $0 } }
}

// MARK: Power

/// Read-only power state, no root needed. Used by the app and by the CLI without the app.
public protocol PowerReading: Sendable {
    func readings() -> PowerReadings
    func privilegeStatus() -> PrivilegeStatus
}

/// Result of a `SleepDisabled` write, read back from IORegistry afterwards.
public struct SleepDisabledWrite: Equatable, Sendable {
    public var requested: Bool
    public var actual: Bool
    /// True when nothing was executed (dry run).
    public var dryRun: Bool

    public init(requested: Bool, actual: Bool, dryRun: Bool) {
        self.requested = requested
        self.actual = actual
        self.dryRun = dryRun
    }

    public var isMismatch: Bool { !dryRun && requested != actual }
}

public enum PowerControlError: Error, Equatable, Sendable {
    /// `sudo -n` refused: the sudoers rule is missing.
    case permissionMissing
    /// The administrator prompt was cancelled.
    case userCancelled
    case commandFailed(command: String, status: Int32)
    case invalidUserName(String)
    /// The home folder cannot be written into the boot-reset daemon (a quote, a control character).
    case invalidHomeFolder(String)
    /// The rule was written but `sudo -n -l` still refuses the pmset write.
    case ruleNotActive
}

/// Everything that changes power state. Every method has a dry-run implementation that logs.
public protocol PowerControlling: PowerReading {
    /// Writes `pmset -a disablesleep`, maintains the ownership flag and the watchdog.
    func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite
    /// Holds or releases the idle-sleep assertion.
    func setIdleAssertion(_ held: Bool) throws
    /// At launch: if we own `SleepDisabled = 1` and do not want it, reset it to 0.
    func reconcileAtLaunch(wantSleepDisabled: Bool) throws
    /// At quit: from now on refuse every acquire, then reset an owned `SleepDisabled = 1`. Waits for
    /// a write already in flight, so a quit during an acquire still ends at 0.
    func releaseForQuit() throws
    /// Installs the sudoers rule through the single administrator prompt.
    func installPrivilegeRule() throws
    /// Removes the sudoers rule through the same prompt.
    func removePrivilegeRule() throws
    /// The sudoers rule of an earlier version is still in place: besides the pmset writes it lets
    /// any process of the account run `/sbin/shutdown -h now` without a password. Reinstalling the
    /// permission writes the current rule over it. Lists only; changes nothing.
    func olderRuleGrantsShutdown() -> Bool
}

extension PowerControlling {
    /// A controller that runs no sudo never sees such a rule.
    public func olderRuleGrantsShutdown() -> Bool { false }
}

// MARK: Shutdown

public enum ShutdownTier: String, Codable, Equatable, Sendable {
    case resetSleepDisabled
    case appleEvent
    /// The detached helper that puts the Mac to sleep if it is still up after the graceful request.
    case fallbackHelper
    /// `pmset sleepnow` when the graceful request cannot be used. Nothing ever forces a power-off.
    case sleepNow
}

public struct ShutdownTierResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case performed
        case loggedOnly
        case skipped(String)
        case failed(String)
        /// Handed to the detached helper with this pid.
        case delegated(pid: Int32)
    }

    public var tier: ShutdownTier
    public var outcome: Outcome

    public init(tier: ShutdownTier, outcome: Outcome) {
        self.tier = tier
        self.outcome = outcome
    }

    public var isFailure: Bool {
        if case .failed = outcome { return true }
        return false
    }
}

/// Set by the app when the owner cancels, work comes back or a control request arrives while the
/// tiers run on their detached task. The executor reads it between tiers, so a cancel during the
/// SleepDisabled reset stops everything after it.
public final class ShutdownCancellation: Sendable {
    private let flag = Locked(false)

    public init() {}

    public func cancel() { flag.withLock { $0 = true } }
    public var isCancelled: Bool { flag.withLock { $0 } }
}

/// Executes the shutdown tiers. Only the dry-run implementation is ever exercised by tests.
public protocol ShutdownExecuting: Sendable {
    /// Probes the Apple-event permission without prompting (`askUserIfNeeded` false).
    func appleEventPermission() -> AppleEventPermission
    /// Runs the tiers in order and returns what happened to each. Returns as soon as the tiers
    /// are issued: a follow-up that must wait is handed to a detached helper (`.delegated`).
    /// Once `cancellation` is set, no helper is spawned and no shutdown event or command is sent.
    func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult]
}

/// Opens the macOS Automation consent dialog for the graceful shutdown event when it is needed.
/// Sends no event. Blocks until the owner answers, so it is never awaited on a request path.
/// Never called in dry run or in tests.
public protocol AutomationConsentRequesting: Sendable {
    func requestConsent() -> AppleEventPermission
}

extension Array where Element == ShutdownTierResult {
    /// The pid of the detached helper the tiers handed the follow-up to, if any.
    public var delegatedHelperPID: Int32? {
        for result in self {
            if case .delegated(let pid) = result.outcome { return pid }
        }
        return nil
    }
}

// MARK: Helper processes

/// A detached helper Last Track started, identified by pid and kernel start time (pid-reuse guard).
public struct HelperProcess: Codable, Equatable, Sendable {
    public var pid: Int32
    /// Seconds since 1970; nil when it could not be read.
    public var startTime: Double?

    public init(pid: Int32, startTime: Double?) {
        self.pid = pid
        self.startTime = startTime
    }
}

/// Finds and stops Last Track's own detached helpers. Every signal is preceded by a check that the
/// pid still is that helper, so a reused pid is never signalled.
public protocol HelperProcessControlling: Sendable {
    func startTime(pid: Int32) -> Double?
    /// Alive, its argv holds `name`, and it started at `helper.startTime` when that is known.
    func isRunning(_ helper: HelperProcess, named name: String) -> Bool
    /// SIGTERM after the same check; true when a signal was sent.
    @discardableResult
    func terminate(_ helper: HelperProcess, named name: String) -> Bool
}

// MARK: End action: sleep

/// Puts the Mac to sleep for the end action `sleep`, through the no-privilege path (`pmset
/// sleepnow`, after the policy released every hold). No Automation consent, no sudo. Production
/// and dry run live in LastTrackPower; tests use `RecordingSystemSleep`.
public protocol SystemSleeping: Sendable {
    func sleepNow() async -> ShutdownTierResult
}

/// Test double: counts the requests, answers `.loggedOnly`.
public final class RecordingSystemSleep: SystemSleeping {
    private let count = Locked(0)

    public init() {}

    public func sleepNow() async -> ShutdownTierResult {
        count.withLock { $0 += 1 }
        return ShutdownTierResult(tier: .sleepNow, outcome: .loggedOnly)
    }

    public var requests: Int { count.withLock { $0 } }
}

// MARK: Display

/// Holds or releases the `PreventUserIdleDisplaySleep` assertion (`Settings.keepDisplayOn`). Needs no
/// privilege and writes no power setting. Production and dry run live in LastTrackPower.
public protocol DisplayHolding: Sendable {
    func setDisplayHold(_ held: Bool) throws
}

/// Test double: remembers every call.
public final class RecordingDisplayHold: DisplayHolding {
    private let calls = Locked<[Bool]>([])

    public init() {}

    public func setDisplayHold(_ held: Bool) throws { calls.withLock { $0.append(held) } }
    public var history: [Bool] { calls.withLock { $0 } }
    public var isHeld: Bool { history.last ?? false }
}

// MARK: Screen lock

public enum ScreenLockOutcome: Equatable, Sendable {
    /// The login framework's immediate-lock call ran.
    case locked
    /// That call could not be resolved at run time: the display was put to sleep instead.
    case displaySlept
    /// Dry run or test: nothing happened.
    case loggedOnly
    case failed(String)
}

/// Locks the screen when the lid closes during this app's lid-closed hold (`PolicyEffect.lockScreen`).
/// Production lives in LastTrackPower and is never called by a test or an agent: the real lock is
/// one of the owner's manual checks. Dry run logs; tests use `RecordingScreenLocker`.
public protocol ScreenLocking: Sendable {
    func lockScreen() -> ScreenLockOutcome
    /// Whether the Mac asks for the password immediately after sleep or the screen saver, when that
    /// can be read without privilege; nil when it cannot be told. For doctor.
    func passwordRequiredImmediately() -> Bool?
}

/// Test double: counts the locks.
public final class RecordingScreenLocker: ScreenLocking {
    private let count = Locked(0)
    public let passwordAnswer: Bool?

    public init(passwordRequiredImmediately: Bool? = nil) { passwordAnswer = passwordRequiredImmediately }

    public func lockScreen() -> ScreenLockOutcome {
        count.withLock { $0 += 1 }
        return .loggedOnly
    }

    public func passwordRequiredImmediately() -> Bool? { passwordAnswer }
    public var locks: Int { count.withLock { $0 } }
}

// MARK: Notifications

/// The system notification centre. Production lives in LastTrackApp (UserNotifications); a dry run
/// uses `LoggingNotifier`, tests `RecordingNotifier`.
public protocol Notifying: Sendable {
    /// The current permission, read without asking.
    func authorization() async -> NotificationAuthorization
    /// Asks for the permission. Called only from the Settings click that turns notifications on,
    /// never from a tick, a control request or a test.
    func requestAuthorization() async -> NotificationAuthorization
    /// Posts one notification (the caller already checked `NotificationEvent.isEnabled`). Does
    /// nothing when the permission is missing.
    func post(_ event: NotificationEvent, text: NotificationText) async
    /// Called on the main actor when the owner clicks a notification: the app opens the panel.
    func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void)
}

/// Dry run: every notification is one log line (event codes only, never a session name).
public final class LoggingNotifier: Notifying {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func authorization() async -> NotificationAuthorization { .unavailable }

    public func requestAuthorization() async -> NotificationAuthorization {
        log.log("dry-run: notification permission request")
        return .unavailable
    }

    public func post(_ event: NotificationEvent, text: NotificationText) async {
        log.log("dry-run: notification \(event.logLine)")
    }

    public func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {}
}

/// Test double: remembers what was posted and how often the permission was asked for.
public final class RecordingNotifier: Notifying {
    private struct State {
        var authorization: NotificationAuthorization
        var posted: [NotificationEvent] = []
        var requests = 0
        var handler: (@MainActor @Sendable () -> Void)?
    }

    private let state: Locked<State>

    public init(authorization: NotificationAuthorization = .authorized) {
        state = Locked(State(authorization: authorization))
    }

    public func authorization() async -> NotificationAuthorization { state.withLock { $0.authorization } }

    public func requestAuthorization() async -> NotificationAuthorization {
        state.withLock {
            $0.requests += 1
            return $0.authorization
        }
    }

    public func post(_ event: NotificationEvent, text: NotificationText) async {
        state.withLock {
            if $0.authorization == .authorized { $0.posted.append(event) }
        }
    }

    public func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
        state.withLock { $0.handler = handler }
    }

    public var posted: [NotificationEvent] { state.withLock { $0.posted } }
    public var authorizationRequests: Int { state.withLock { $0.requests } }
    /// Simulates a click on a notification.
    @MainActor public func click() { state.withLock { $0.handler }?() }
}

// MARK: Bringing a session's app to the front

/// Brings the application that owns a session to the front: walks up the parent processes from
/// `pid` to the first regular application (a terminal, an editor) and activates it. Needs no
/// permission; does nothing when there is none. Production lives in LastTrackApp (AppKit).
public protocol ApplicationActivating: Sendable {
    /// True when an application was activated.
    @discardableResult
    func activateApplication(owning pid: Int32) -> Bool
}

/// Dry run: logs the pid it would have started from.
public struct LoggingApplicationActivator: ApplicationActivating {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func activateApplication(owning pid: Int32) -> Bool {
        log.log("dry-run: activate the application owning pid \(pid)")
        return false
    }
}

/// Test double: remembers the pids.
public final class RecordingApplicationActivator: ApplicationActivating {
    private let pids = Locked<[Int32]>([])

    public init() {}

    public func activateApplication(owning pid: Int32) -> Bool {
        pids.withLock { $0.append(pid) }
        return true
    }

    public var activated: [Int32] { pids.withLock { $0 } }
}
