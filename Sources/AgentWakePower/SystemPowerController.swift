import AgentWakeCore
import Darwin
import Foundation
import Synchronization

/// What `SystemPowerController` touches in the system, injectable so tests run every path on fakes.
public struct SystemPowerEnvironment: Sendable {
    public var runner: any CommandRunning
    public var probe: any PowerProbing
    public var assertions: any IdleAssertionCreating
    /// The pid the watchdog waits on.
    public var appPID: Int32
    /// Login name written into the sudoers rule.
    public var userName: String
    /// SleepDisabled is read back up to this many times after a write before a mismatch is reported.
    public var readBackAttempts: Int
    public var pause: @Sendable (TimeInterval) -> Void

    public init(
        runner: any CommandRunning, probe: any PowerProbing, assertions: any IdleAssertionCreating,
        appPID: Int32, userName: String, readBackAttempts: Int = 10,
        pause: @escaping @Sendable (TimeInterval) -> Void = { _ in }
    ) {
        self.runner = runner
        self.probe = probe
        self.assertions = assertions
        self.appPID = appPID
        self.userName = userName
        self.readBackAttempts = max(1, readBackAttempts)
        self.pause = pause
    }

    public static var live: SystemPowerEnvironment {
        SystemPowerEnvironment(
            runner: SystemCommandRunner(), probe: IOKitPowerProbe(), assertions: IOPMIdleAssertion(),
            appPID: getpid(), userName: NSUserName(), readBackAttempts: 10,
            pause: { Thread.sleep(forTimeInterval: $0) }
        )
    }
}

/// Real power control. Only the owner's manual end-of-build checks may exercise the writing paths;
/// tests and agents use `DryRunPowerController`.
///
/// - `readings()`: `SleepDisabled` and `AppleClamshellState` from IORegistry `IOPMrootDomain`,
///   battery through IOPS, thermal from `ProcessInfo`; no root, never throws.
/// - `privilegeStatus()`: `sudo -n -l /usr/bin/pmset -a disablesleep 1` exit 0 -> `.installed`.
/// - `setSleepDisabled`: `sudo -n pmset -a disablesleep 1|0`, read back, ownership flag, watchdog.
///   Ownership rule: a 1 that AgentWake did not set is never taken over nor reset, so a 1 found
///   without the flag is left alone in both directions.
/// - `setIdleAssertion`: one `PreventUserIdleSystemSleep` assertion, created or released once.
/// - `reconcileAtLaunch`: flag present and 1 not wanted -> write 0 (or just drop a flag already moot).
/// - `installPrivilegeRule` / `removePrivilegeRule`: the single administrator prompt.
/// - `releaseForQuit`: latches the controller closed (every later acquire is refused), then resets.
/// Every write holds one lock, so a quit that lands during an acquire waits for it and then resets.
/// The app calls `releaseForQuit` on quit and SIGTERM.
public final class SystemPowerController: PowerControlling {
    public let paths: AgentWakePaths
    public let log: any EventLogging
    public let environment: SystemPowerEnvironment

    private struct State {
        var watchdogPID: Int32?
        var assertionID: UInt32?
    }
    private let state = Mutex(State())
    /// Serialises every SleepDisabled write (acquire, release, launch reconcile, the flag part of
    /// the rule removal, shutdown tier 1). The value is `closed`: set at quit, after which acquire
    /// is refused. Separate from `state` because Mutex is not recursive and the watchdog helpers
    /// take `state`.
    private let writeLock = Mutex(false)

    public static let assertionName = "AgentWake : capot fermé"

    public convenience init(paths: AgentWakePaths, log: any EventLogging) {
        self.init(paths: paths, log: log, environment: .live)
    }

    public init(paths: AgentWakePaths, log: any EventLogging, environment: SystemPowerEnvironment) {
        self.paths = paths
        self.log = log
        self.environment = environment
    }

    // MARK: Reading

    public func readings() -> PowerReadings { environment.probe.readings() }

    public func privilegeStatus() -> PrivilegeStatus {
        let result = environment.runner.run(PowerCommands.privilegeCheck)
        if result.timedOut {
            log.log("privilege check timed out after \(Int(PowerCommands.probeTimeout)) s")
            return .unknown
        }
        return result.succeeded ? .installed : .missing
    }

    // MARK: SleepDisabled

    public var ownsSleepDisabled: Bool {
        FileManager.default.fileExists(atPath: flagPath)
    }

    public func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite {
        try writeLock.withLock { closed in
            disabled ? try acquire(closed: closed) : try release(command: PowerCommands.setSleepDisabled(false))
        }
    }

    public func releaseForQuit() throws {
        try writeLock.withLock { closed in
            closed = true
            _ = try release(command: PowerCommands.setSleepDisabled(false).withTimeout(PowerCommands.quitTimeout))
        }
    }

    /// Caller holds `writeLock`.
    private func acquire(closed: Bool) throws -> SleepDisabledWrite {
        if closed {
            log.log("SleepDisabled 1 refused: AgentWake is quitting")
            return SleepDisabledWrite(requested: true, actual: environment.probe.sleepDisabled() ?? false, dryRun: false)
        }
        let owned = ownsSleepDisabled
        if !owned, environment.probe.sleepDisabled() == true {
            log.log("SleepDisabled is already 1 and was not set by AgentWake: left as is")
            return SleepDisabledWrite(requested: true, actual: true, dryRun: false)
        }
        // Flag and watchdog come before the write so a crash right after it still gets cleaned up.
        if !owned { try createFlag() }
        try ensureWatchdog()
        do {
            try runSudo(PowerCommands.setSleepDisabled(true))
        } catch {
            if !owned { removeFlag() }
            stopWatchdog()
            throw error
        }
        let actual = readBack(expecting: true)
        log.log("SleepDisabled set to 1, read back \(actual ? 1 : 0)")
        return SleepDisabledWrite(requested: true, actual: actual, dryRun: false)
    }

    /// Caller holds `writeLock`. The flag goes only once the final read shows 0.
    private func release(command: ExternalCommand) throws -> SleepDisabledWrite {
        guard ownsSleepDisabled else {
            let actual = environment.probe.sleepDisabled() ?? false
            if actual { log.log("SleepDisabled is 1 but was not set by AgentWake: left as is") }
            stopWatchdog()
            return SleepDisabledWrite(requested: false, actual: actual, dryRun: false)
        }
        try runSudo(command)
        let actual = readBack(expecting: false)
        if !actual {
            removeFlag()
            stopWatchdog()
        }
        log.log("SleepDisabled set to 0, read back \(actual ? 1 : 0)")
        return SleepDisabledWrite(requested: false, actual: actual, dryRun: false)
    }

    public func reconcileAtLaunch(wantSleepDisabled: Bool) throws {
        try writeLock.withLock { _ in try reconcile(wantSleepDisabled: wantSleepDisabled) }
    }

    /// Caller holds `writeLock`.
    private func reconcile(wantSleepDisabled: Bool) throws {
        guard ownsSleepDisabled else {
            if environment.probe.sleepDisabled() == true {
                log.log("launch: SleepDisabled is 1 without the ownership flag, not ours, left as is")
            }
            return
        }
        guard !wantSleepDisabled else { return }
        if environment.probe.sleepDisabled() == false {
            log.log("launch: ownership flag found but SleepDisabled is already 0, flag removed")
            removeFlag()
            return
        }
        log.log("launch: resetting SleepDisabled left at 1 by a previous run")
        _ = try release(command: PowerCommands.setSleepDisabled(false))
    }

    /// Polls IORegistry until it shows the requested value; returns what it last saw.
    private func readBack(expecting value: Bool) -> Bool {
        var last: Bool?
        for attempt in 0..<environment.readBackAttempts {
            last = environment.probe.sleepDisabled()
            if last == value { return value }
            if attempt + 1 < environment.readBackAttempts { environment.pause(0.2) }
        }
        guard let last else {
            log.log("SleepDisabled read-back unavailable, assuming \(value ? 1 : 0)")
            return value
        }
        log.log("SleepDisabled mismatch: asked \(value ? 1 : 0), reads \(last ? 1 : 0)")
        return last
    }

    /// A write that times out is not an error: its effect is unknown, and the read-back that
    /// follows decides what happened.
    private func runSudo(_ command: ExternalCommand) throws {
        let result = environment.runner.run(command)
        guard !result.succeeded else { return }
        if result.timedOut {
            log.log("command timed out, the read-back decides: \(command.commandLine)")
            return
        }
        // sudo -n reports its own refusals on stderr with a "sudo:" prefix; pmset failures do not.
        if result.stderr.hasPrefix("sudo:") {
            log.log("permission missing for \(command.commandLine)")
            throw PowerControlError.permissionMissing
        }
        log.log("command failed (\(result.status)): \(command.commandLine)")
        throw PowerControlError.commandFailed(command: command.commandLine, status: result.status)
    }

    // MARK: Ownership flag

    private var flagPath: String { paths.sleepDisabledOwnershipFlag.path(percentEncoded: false) }

    private func createFlag() throws {
        let folder = paths.applicationSupport
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: flagPath, contents: Data()) else {
            throw PowerControlError.commandFailed(command: "create \(flagPath)", status: errno)
        }
    }

    private func removeFlag() {
        try? FileManager.default.removeItem(atPath: flagPath)
    }

    // MARK: Watchdog

    public var watchdogPID: Int32? { state.withLock { $0.watchdogPID } }

    private func ensureWatchdog() throws {
        if let pid = state.withLock({ $0.watchdogPID }), environment.runner.isDetachedRunning(pid: pid) { return }
        let command = PowerCommands.watchdog(appPID: environment.appPID, ownershipFlag: paths.sleepDisabledOwnershipFlag)
        let pid = try environment.runner.spawnDetached(command)
        state.withLock { $0.watchdogPID = pid }
        log.log("watchdog started, pid \(pid)")
    }

    private func stopWatchdog() {
        guard let pid = state.withLock({ state in
            defer { state.watchdogPID = nil }
            return state.watchdogPID
        }) else { return }
        environment.runner.terminateDetached(pid: pid)
        log.log("watchdog stopped, pid \(pid)")
    }

    // MARK: Idle assertion

    public func setIdleAssertion(_ held: Bool) throws {
        try state.withLock { state in
            if held, state.assertionID == nil {
                switch environment.assertions.create(name: Self.assertionName) {
                case .success(let id): state.assertionID = id
                case .failure(let error):
                    throw PowerControlError.commandFailed(command: "IOPMAssertionCreateWithName", status: error.code)
                }
            } else if !held, let id = state.assertionID {
                environment.assertions.release(id)
                state.assertionID = nil
            }
        }
    }

    // MARK: Privilege rule

    public func installPrivilegeRule() throws {
        let script = try SudoersRule.installScript(for: environment.userName)
        try runAdministratorPrompt(script, prompt: PrivilegePromptWording.install)
        log.log("sudoers rule installed at \(SudoersRule.path)")
        // Without `#includedir /private/etc/sudoers.d` the file is inert; say so now rather than
        // failing silently at the first lid-closed night.
        guard privilegeStatus() == .installed else {
            log.log("sudoers rule installed but sudo -n -l still refuses")
            throw PowerControlError.commandFailed(command: PowerCommands.privilegeCheck.commandLine, status: 1)
        }
    }

    /// The prompt itself runs outside `writeLock` (it stays open while the owner reads it); the
    /// flag and watchdog cleanup after it takes the lock.
    public func removePrivilegeRule() throws {
        let owned = writeLock.withLock { _ in ownsSleepDisabled }
        try runAdministratorPrompt(SudoersRule.removeScript(resetSleepDisabled: owned), prompt: PrivilegePromptWording.remove)
        if owned {
            writeLock.withLock { _ in
                removeFlag()
                stopWatchdog()
            }
        }
        log.log("sudoers rule removed")
    }

    private func runAdministratorPrompt(_ script: String, prompt: String) throws {
        let command = PowerCommands.administratorPrompt(shellScript: script, prompt: prompt)
        let result = environment.runner.run(command)
        guard !result.succeeded else { return }
        if result.stderr.contains("(-128)") {
            log.log("administrator prompt cancelled")
            throw PowerControlError.userCancelled
        }
        log.log("administrator prompt failed (\(result.status))")
        throw PowerControlError.commandFailed(command: "\(PowerCommands.osascript) (administrator prompt)", status: result.status)
    }
}
