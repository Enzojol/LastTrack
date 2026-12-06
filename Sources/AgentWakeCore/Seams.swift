import Foundation
import Synchronization

// MARK: Processes

/// One row of the process table.
public struct ProcessEntry: Codable, Equatable, Sendable {
    public var pid: Int32
    public var parentPID: Int32
    /// Full command line, arguments joined by spaces.
    public var commandLine: String

    public init(pid: Int32, parentPID: Int32, commandLine: String) {
        self.pid = pid
        self.parentPID = parentPID
        self.commandLine = commandLine
    }
}

/// Process queries the scanner needs. Production: `kill(pid, 0)`, libproc/sysctl.
public protocol ProcessInspecting: Sendable {
    func isAlive(pid: Int32) -> Bool
    /// Alive, a Claude Code binary, and (when given) started at `procStart`
    /// (the session file's `ps lstart` string), which rules out pid reuse.
    func isClaude(pid: Int32, procStart: String?) -> Bool
    func listProcesses() -> [ProcessEntry]
    /// Stopped by a signal (SIGSTOP, SIGTSTP, ^Z): it cannot progress until SIGCONT.
    func isStopped(pid: Int32) -> Bool
    /// User plus system CPU seconds the process has used so far (no root); nil when unreadable.
    func cpuTime(pid: Int32) -> TimeInterval?
}

/// Test double: answers from fixed sets.
public struct FakeProcessInspector: ProcessInspecting {
    public var alive: Set<Int32>
    public var claude: Set<Int32>
    public var processes: [ProcessEntry]
    public var stopped: Set<Int32>
    /// CPU seconds per pid; a pid missing here reads as unknown.
    public var cpu: [Int32: TimeInterval]

    /// `claude` defaults to `alive`.
    public init(
        alive: Set<Int32> = [], claude: Set<Int32>? = nil, processes: [ProcessEntry] = [], stopped: Set<Int32> = [],
        cpu: [Int32: TimeInterval] = [:]
    ) {
        self.alive = alive
        self.claude = claude ?? alive
        self.processes = processes
        self.stopped = stopped
        self.cpu = cpu
    }

    public func isAlive(pid: Int32) -> Bool { alive.contains(pid) }
    public func isClaude(pid: Int32, procStart: String?) -> Bool { alive.contains(pid) && claude.contains(pid) }
    public func listProcesses() -> [ProcessEntry] { processes }
    public func isStopped(pid: Int32) -> Bool { alive.contains(pid) && stopped.contains(pid) }
    public func cpuTime(pid: Int32) -> TimeInterval? { cpu[pid] }
}

// MARK: Clock

/// Wall-clock time, injected so ticks and elapsed times are testable.
/// (Named to avoid Swift's own `Clock` protocol.)
public protocol WallClock: Sendable {
    func now() -> Date
}

public struct SystemWallClock: WallClock {
    public init() {}
    public func now() -> Date { Date() }
}

public final class ManualWallClock: WallClock {
    private let current: Mutex<Date>

    public init(_ start: Date) { current = Mutex(start) }

    public func now() -> Date { current.withLock { $0 } }
    public func set(_ date: Date) { current.withLock { $0 = date } }
    public func advance(by seconds: TimeInterval) { current.withLock { $0 += seconds } }
}

// MARK: Logging

/// One English line per call. Dry-run implementations log here instead of acting.
public protocol EventLogging: Sendable {
    func log(_ line: String)
}

public final class MemoryEventLog: EventLogging {
    private let storage = Mutex<[String]>([])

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
}

// MARK: Shutdown

public enum ShutdownTier: String, Codable, Equatable, Sendable {
    case resetSleepDisabled
    case appleEvent
    /// The detached helper that puts the Mac to sleep if it is still up after the graceful request.
    case fallbackHelper
    case sudoShutdown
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

/// Executes the shutdown tiers. Only the dry-run implementation is ever exercised by tests.
public protocol ShutdownExecuting: Sendable {
    /// Probes the Apple-event permission without prompting (`askUserIfNeeded` false).
    func appleEventPermission() -> AppleEventPermission
    /// Runs the tiers in order and returns what happened to each. Returns as soon as the tiers
    /// are issued: a follow-up that must wait is handed to a detached helper (`.delegated`).
    func execute() async -> [ShutdownTierResult]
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

/// A detached helper AgentWake started, identified by pid and kernel start time (pid-reuse guard).
public struct HelperProcess: Codable, Equatable, Sendable {
    public var pid: Int32
    /// Seconds since 1970; nil when it could not be read.
    public var startTime: Double?

    public init(pid: Int32, startTime: Double?) {
        self.pid = pid
        self.startTime = startTime
    }
}

/// Finds and stops AgentWake's own detached helpers. Every signal is preceded by a check that the
/// pid still is that helper, so a reused pid is never signalled.
public protocol HelperProcessControlling: Sendable {
    func startTime(pid: Int32) -> Double?
    /// Alive, its argv holds `name`, and it started at `helper.startTime` when that is known.
    func isRunning(_ helper: HelperProcess, named name: String) -> Bool
    /// SIGTERM after the same check; true when a signal was sent.
    @discardableResult
    func terminate(_ helper: HelperProcess, named name: String) -> Bool
}
