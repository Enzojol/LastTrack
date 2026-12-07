import LastTrackCore
import Darwin
import Foundation

/// What `SystemPowerController` touches in the system, injectable so tests run every path on fakes.
public struct SystemPowerEnvironment: Sendable {
    public var runner: any CommandRunning
    public var probe: any PowerProbing
    public var assertions: any IdleAssertionCreating
    /// The pid the watchdog waits on.
    public var appPID: Int32
    /// Login name written into the sudoers rule.
    public var userName: String
    /// The owner's home folder, whose support folder the boot-reset daemon watches.
    public var homeFolder: String
    /// SleepDisabled is read back up to this many times after a write before a mismatch is reported.
    public var readBackAttempts: Int
    public var pause: @Sendable (TimeInterval) -> Void
    /// Finds and stops a watchdog left by a previous run.
    public var helpers: any HelperProcessControlling

    public init(
        runner: any CommandRunning, probe: any PowerProbing, assertions: any IdleAssertionCreating,
        appPID: Int32, userName: String, homeFolder: String, readBackAttempts: Int = 10,
        pause: @escaping @Sendable (TimeInterval) -> Void = { _ in },
        helpers: any HelperProcessControlling = SystemHelperProcesses()
    ) {
        self.runner = runner
        self.probe = probe
        self.assertions = assertions
        self.appPID = appPID
        self.userName = userName
        self.homeFolder = homeFolder
        self.readBackAttempts = max(1, readBackAttempts)
        self.pause = pause
        self.helpers = helpers
    }

    public static var live: SystemPowerEnvironment {
        SystemPowerEnvironment(
            runner: SystemCommandRunner(), probe: IOKitPowerProbe(), assertions: IOPMIdleAssertion(),
            appPID: getpid(), userName: NSUserName(), homeFolder: NSHomeDirectory(), readBackAttempts: 10,
            pause: { Thread.sleep(forTimeInterval: $0) }, helpers: SystemHelperProcesses()
        )
    }
}

/// Real power control. Only the owner's manual end-of-build checks may exercise the writing paths;
/// tests and agents use `DryRunPowerController`.
///
/// - `readings()`: `SleepDisabled` and `AppleClamshellState` from IORegistry `IOPMrootDomain`,
///   battery through IOPS, thermal from `ProcessInfo`; no root, never throws.
/// - `privilegeStatus()`: `sudo -n -l /usr/bin/pmset -a disablesleep 1` exit 0 -> `.installed`.
/// - `olderRuleGrantsShutdown()`: the rule of an earlier version, which also granted a shutdown.
/// - `setSleepDisabled`: `sudo -n pmset -a disablesleep 1|0`, read back, ownership flag, watchdog.
///   The watchdog also releases when the app stops touching its heartbeat (a frozen app).
///   Ownership rule: a 1 that Last Track did not set is never taken over nor reset, so a 1 found
///   without a flag is left alone in both directions. Each acquire by a new owner creates its own
///   flag `sleep-disabled-owned.<id>` (app pid and watchdog pid inside) watched by its own
///   watchdog, which tests and removes only that file, so an old watchdog never undoes a newer hold.
/// - `setIdleAssertion`: one `PreventUserIdleSystemSleep` assertion, created or released once.
/// - `reconcileAtLaunch`: every leftover flag's watchdog (alive, argv `lasttrack-watchdog`) gets
///   SIGTERM first; then flag present and 1 not wanted -> write 0 (or just drop flags already moot).
/// - `installPrivilegeRule` / `removePrivilegeRule`: the single administrator prompt.
/// - `releaseForQuit`: latches the controller closed (every later acquire is refused), then resets.
/// Every write holds one lock, so a quit that lands during an acquire waits for it and then resets.
/// The app calls `releaseForQuit` on quit and SIGTERM.
public final class SystemPowerController: PowerControlling {
    public let paths: LastTrackPaths
    public let log: any EventLogging
    public let environment: SystemPowerEnvironment

    private struct State {
        var watchdogPID: Int32?
        var assertionID: UInt32?
        /// This instance's own flag, while it owns SleepDisabled = 1.
        var flag: URL?
        /// Text of the last `command failed` line, until a command succeeds. While a failure keeps
        /// repeating, neither it nor the watchdog started/stopped lines around it are logged again.
        var repeatingFailure: String?
    }
    private let state = Locked(State())
    /// Serialises every SleepDisabled write (acquire, release, launch reconcile, the flag part of
    /// the rule removal, shutdown tier 1). The value is `closed`: set at quit, after which acquire
    /// is refused. Separate from `state` because Locked is not recursive and the watchdog helpers
    /// take `state`.
    private let writeLock = Locked(false)

    /// Shown by `pmset -g assertions`. System-visible output, so one English name whatever the
    /// language, like the log lines.
    public static let assertionName = "\(LastTrackVersion.appName): agents at work"

    public convenience init(paths: LastTrackPaths, log: any EventLogging) {
        self.init(paths: paths, log: log, environment: .live)
    }

    public init(paths: LastTrackPaths, log: any EventLogging, environment: SystemPowerEnvironment) {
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

    /// `sudo -n -l /sbin/shutdown -h now` exits 0 while `-r now` does not: only the rule of an
    /// earlier version grants that exact line. Both exiting 0 is a wider grant (`NOPASSWD: ALL`,
    /// say) that reinstalling would not change, so it is not reported; nor is a probe that hangs.
    public func olderRuleGrantsShutdown() -> Bool {
        guard environment.runner.run(PowerCommands.olderRuleCheck).succeeded else { return false }
        let wider = environment.runner.run(PowerCommands.widerShutdownCheck)
        return !wider.succeeded && !wider.timedOut
    }

    // MARK: SleepDisabled

    /// Any ownership flag of this mode exists, the legacy name and other owners' included.
    public var ownsSleepDisabled: Bool {
        !paths.existingOwnershipFlags().isEmpty
    }

    /// The flag this instance created, while it holds.
    public var ownedFlag: URL? { state.withLock { $0.flag } }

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
            log.log("SleepDisabled 1 refused: Last Track is quitting")
            return SleepDisabledWrite(requested: true, actual: environment.probe.sleepDisabled() ?? false, dryRun: false)
        }
        let owned = ownsSleepDisabled
        if !owned, environment.probe.sleepDisabled() == true {
            log.log("SleepDisabled is already 1 and was not set by Last Track: left as is")
            return SleepDisabledWrite(requested: true, actual: true, dryRun: false)
        }
        // Flag and watchdog come before the write so a crash right after it still gets cleaned up.
        var created: URL?
        let flag: URL
        if let existing = ownedFlag, FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)) {
            flag = existing
        } else {
            flag = try createFlag()
            created = flag
        }
        let retrying = state.withLock { $0.repeatingFailure != nil }
        do {
            try ensureWatchdog(flag: flag, quiet: retrying)
            try runSudo(PowerCommands.setSleepDisabled(true))
        } catch {
            // Undo only what this call set up. A reused flag still guards our 1 (a release that
            // did not take): its watchdog must stay.
            if let created {
                removeFlags([created])
                stopWatchdog(quiet: retrying)
            }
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
            if actual { log.log("SleepDisabled is 1 but was not set by Last Track: left as is") }
            stopWatchdog()
            return SleepDisabledWrite(requested: false, actual: actual, dryRun: false)
        }
        try runSudo(command)
        let actual = readBack(expecting: false)
        if !actual {
            removeFlags(paths.existingOwnershipFlags())
            stopWatchdog()
        }
        log.log("SleepDisabled set to 0, read back \(actual ? 1 : 0)")
        return SleepDisabledWrite(requested: false, actual: actual, dryRun: false)
    }

    public func reconcileAtLaunch(wantSleepDisabled: Bool) throws {
        try writeLock.withLock { _ in try reconcile(wantSleepDisabled: wantSleepDisabled) }
    }

    /// Caller holds `writeLock`. Leftover flags are a previous run's: their watchdogs are stopped
    /// before anything is read or written, so none can fire after this run takes a new hold.
    private func reconcile(wantSleepDisabled: Bool) throws {
        let mine = ownedFlag
        let leftovers = paths.existingOwnershipFlags().filter { $0 != mine }
        guard !leftovers.isEmpty else {
            if environment.probe.sleepDisabled() == true {
                log.log("launch: SleepDisabled is 1 without the ownership flag, not ours, left as is")
            }
            return
        }
        for flag in leftovers { stopLeftoverWatchdog(flag: flag) }
        guard !wantSleepDisabled else { return }
        if environment.probe.sleepDisabled() == false {
            log.log("launch: ownership flag found but SleepDisabled is already 0, flag removed")
            removeFlags(leftovers)
            return
        }
        log.log("launch: resetting SleepDisabled left at 1 by a previous run")
        try runSudo(PowerCommands.setSleepDisabled(false))
        let actual = readBack(expecting: false)
        if !actual { removeFlags(leftovers) }
        log.log("SleepDisabled set to 0, read back \(actual ? 1 : 0)")
    }

    /// SIGTERM to the watchdog named in `flag` when it is still that watchdog (it traps only HUP
    /// and INT), then up to 2 s for it to go.
    private func stopLeftoverWatchdog(flag: URL) {
        guard let pid = OwnershipFlag.read(flag)?.watchdogPID else { return }
        let watchdog = HelperProcess(pid: pid, startTime: nil)
        let name = PowerCommands.watchdogProcessName
        guard environment.helpers.isRunning(watchdog, named: name) else { return }
        environment.helpers.terminate(watchdog, named: name)
        log.log("launch: leftover watchdog \(pid) sent SIGTERM")
        for _ in 0..<20 where environment.helpers.isRunning(watchdog, named: name) {
            environment.pause(0.1)
        }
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
        guard !result.succeeded else {
            state.withLock { $0.repeatingFailure = nil }
            return
        }
        if result.timedOut {
            log.log("command timed out, the read-back decides: \(command.commandLine)")
            return
        }
        // sudo -n reports its own refusals on stderr with a "sudo:" prefix; pmset failures do not.
        if result.stderr.hasPrefix("sudo:") {
            log.log("permission missing for \(command.commandLine)")
            throw PowerControlError.permissionMissing
        }
        let line = "command failed (\(result.status)): \(command.commandLine)"
        let repeated = state.withLock { state in
            defer { state.repeatingFailure = line }
            return state.repeatingFailure == line
        }
        if !repeated { log.log(line) }
        throw PowerControlError.commandFailed(command: command.commandLine, status: result.status)
    }

    // MARK: Ownership flag

    private func createFlag() throws -> URL {
        let folder = paths.applicationSupport
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let flag = paths.ownershipFlag(id: UUID().uuidString)
        let path = flag.path(percentEncoded: false)
        guard FileManager.default.createFile(atPath: path, contents: OwnershipFlag(appPID: environment.appPID).data) else {
            throw PowerControlError.commandFailed(command: "create \(path)", status: errno)
        }
        state.withLock { $0.flag = flag }
        return flag
    }

    private func removeFlags(_ flags: [URL]) {
        for flag in flags { try? FileManager.default.removeItem(at: flag) }
        state.withLock { state in
            if let current = state.flag, flags.contains(current) { state.flag = nil }
        }
    }

    // MARK: Watchdog

    public var watchdogPID: Int32? { state.withLock { $0.watchdogPID } }

    private func ensureWatchdog(flag: URL, quiet: Bool = false) throws {
        if let pid = state.withLock({ $0.watchdogPID }), environment.runner.isDetachedRunning(pid: pid) { return }
        // A fresh heartbeat first: the watchdog must not find an old one from an earlier hold.
        WatchdogHeartbeat.touch(paths.sleepDisabledHeartbeat)
        let command = PowerCommands.watchdog(
            appPID: environment.appPID, ownershipFlag: flag, heartbeat: paths.sleepDisabledHeartbeat)
        let pid = try environment.runner.spawnDetached(command)
        state.withLock { $0.watchdogPID = pid }
        // The flag names its watchdog, so the next launch can stop it if this run dies.
        try? OwnershipFlag(appPID: environment.appPID, watchdogPID: pid).data.write(to: flag)
        if !quiet { log.log("watchdog started, pid \(pid)") }
    }

    private func stopWatchdog(quiet: Bool = false) {
        guard let pid = state.withLock({ state in
            defer { state.watchdogPID = nil }
            return state.watchdogPID
        }) else { return }
        environment.runner.terminateDetached(pid: pid)
        if !quiet { log.log("watchdog stopped, pid \(pid)") }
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
        let script = try SudoersRule.installScript(for: environment.userName, home: environment.homeFolder)
        try runAdministratorPrompt(script, prompt: PrivilegePromptWording.install)
        log.log("sudoers rule installed at \(SudoersRule.path)")
        // Without `#includedir /private/etc/sudoers.d` the file is inert; say so now rather than
        // failing silently at the first lid-closed night.
        guard privilegeStatus() == .installed else {
            log.log("sudoers rule installed but sudo -n -l still refuses")
            throw PowerControlError.ruleNotActive
        }
    }

    /// The prompt itself runs outside `writeLock` (it stays open while the owner reads it); the
    /// flag and watchdog cleanup after it takes the lock.
    public func removePrivilegeRule() throws {
        let owned = writeLock.withLock { _ in ownsSleepDisabled }
        try runAdministratorPrompt(SudoersRule.removeScript(resetSleepDisabled: owned), prompt: PrivilegePromptWording.remove)
        if owned {
            writeLock.withLock { _ in
                removeFlags(paths.existingOwnershipFlags())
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

/// Content of an ownership flag: "app=<pid> watchdog=<pid>". The legacy flag is empty.
struct OwnershipFlag: Equatable {
    var appPID: Int32
    var watchdogPID: Int32?

    var data: Data {
        Data("app=\(appPID)\(watchdogPID.map { " watchdog=\($0)" } ?? "")\n".utf8)
    }

    static func read(_ url: URL) -> OwnershipFlag? {
        guard let data = try? Data(contentsOf: url), data.count < 256 else { return nil }
        var app: Int32?
        var watchdog: Int32?
        for field in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace) {
            let parts = field.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let value = Int32(parts[1]) else { continue }
            if parts[0] == "app" { app = value }
            if parts[0] == "watchdog" { watchdog = value }
        }
        guard let app else { return nil }
        return OwnershipFlag(appPID: app, watchdogPID: watchdog)
    }
}
