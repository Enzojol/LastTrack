import LastTrackCore
import Foundation

/// Real shutdown. Never exercised by tests or agents.
///
/// `execute(cancellation:)` issues the tiers and returns at once; nothing that has to wait lives in the app,
/// because a graceful shutdown asks Last Track itself to quit:
/// 1. `.resetSleepDisabled`: `power.setSleepDisabled(false)` (the setting survives a reboot, and
///    `pmset sleepnow` obeys it). A failure is logged and reported; the next tiers still run.
/// 2. `.appleEvent`: `kAEShutDown` to loginwindow, graceful, sent only when the Automation consent
///    is `.granted`. With `.wouldPrompt` or `.unknown` the send could block on a consent dialog that
///    nobody answers at night, so those count as "could not be sent", like `.denied` or a send error.
/// 3. Delivered: just before the send, `.fallbackHelper` is spawned detached (setsid, stdio to
///    /dev/null), so the quit loginwindow sends cannot come first. After `fallbackDelay` seconds, if
///    the Mac is still up (an app with unsaved work refused) and nobody used the keyboard or mouse
///    meanwhile, it runs `pmset sleepnow` and reopens Last Track. It never forces a power-off. If
///    the send throws, the helper is terminated and the event counts as not sent.
/// 4. Not sent: `pmset sleepnow` at once, and nothing else. The app never forces a power-off, so no
///    app is closed without the chance to ask about unsaved work. A sleep loses nothing. No helper.
///
/// The cancellation is read after tier 1 (which can take 17 s when sudo hangs), after the helper is
/// spawned and before the sleep: once it is set, the helper is terminated if it exists and nothing
/// more is spawned, sent or run.
public final class SystemShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging
    public let fallbackDelay: TimeInterval
    public let runner: any CommandRunning
    public let appleEvents: any ShutdownAppleEventSending
    /// Bundle the helper reopens, and the log it appends to.
    public let appPath: String
    public let logPath: String

    public convenience init(power: any PowerControlling, log: any EventLogging, appPath: String, logPath: String) {
        self.init(
            power: power, log: log, fallbackDelay: Tunables.shutdownFallbackDelay, runner: SystemCommandRunner(),
            appleEvents: LoginwindowShutdownEvent(), appPath: appPath, logPath: logPath)
    }

    public init(
        power: any PowerControlling, log: any EventLogging, fallbackDelay: TimeInterval,
        runner: any CommandRunning, appleEvents: any ShutdownAppleEventSending, appPath: String, logPath: String
    ) {
        self.power = power
        self.log = log
        self.fallbackDelay = fallbackDelay
        self.runner = runner
        self.appleEvents = appleEvents
        self.appPath = appPath
        self.logPath = logPath
    }

    /// The outcome text of a sleep that ran after SleepDisabled could not be reset.
    public static let sleepMayBeBlocked = "sleep requested, but SleepDisabled could not be reset: the Mac may still be awake"

    public func appleEventPermission() -> AppleEventPermission { appleEvents.permission() }

    public var fallbackCommand: ExternalCommand {
        PowerCommands.shutdownFallback(delay: fallbackDelay, appPath: appPath, logPath: logPath)
    }

    public func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult] {
        var results: [ShutdownTierResult] = []

        log.log("shutdown tier resetSleepDisabled")
        do {
            let write = try power.setSleepDisabled(false)
            if write.actual { log.log("shutdown: SleepDisabled still reads 1, pmset sleepnow would be blocked") }
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: write.actual ? .failed("SleepDisabled still 1") : .performed))
        } catch {
            log.log("shutdown: SleepDisabled reset failed: \(error)")
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: .failed("\(error)")))
        }

        guard !cancellation.isCancelled else { return results + cancelledEvent() }

        let permission = appleEvents.permission()
        guard permission == .granted else {
            log.log("shutdown tier appleEvent not sent: Automation consent \(permission.rawValue)")
            results.append(ShutdownTierResult(tier: .appleEvent, outcome: .skipped("consent \(permission.rawValue)")))
            return results + sleepInstead(cancellation: cancellation, resetFailed: resetFailed(results))
        }

        log.log("shutdown tier fallbackHelper: spawn \(PowerCommands.shutdownFallbackProcessName) \(fallbackCommand.arguments.dropFirst(3).joined(separator: " "))")
        var helper: Int32?
        do {
            helper = try runner.spawnDetached(fallbackCommand)
        } catch {
            log.log("shutdown: fallback helper not started: \(error)")
        }

        guard !cancellation.isCancelled else {
            if let helper { runner.terminateDetached(pid: helper) }
            return results + cancelledEvent()
        }

        log.log("shutdown tier appleEvent")
        do {
            try appleEvents.sendShutdown()
        } catch {
            log.log("shutdown Apple event failed: \(error)")
            if let helper { runner.terminateDetached(pid: helper) }
            results.append(ShutdownTierResult(tier: .appleEvent, outcome: .failed("\(error)")))
            return results + sleepInstead(cancellation: cancellation, resetFailed: resetFailed(results))
        }
        results.append(ShutdownTierResult(tier: .appleEvent, outcome: .performed))
        if let helper {
            log.log("shutdown: follow-up delegated to pid \(helper)")
            results.append(ShutdownTierResult(tier: .fallbackHelper, outcome: .delegated(pid: helper)))
        } else {
            results.append(ShutdownTierResult(tier: .fallbackHelper, outcome: .failed("spawn failed")))
        }
        return results
    }

    /// Cancelled before the event: nothing is sent and the Mac is not put to sleep.
    private func cancelledEvent() -> [ShutdownTierResult] {
        log.log("shutdown: cancelled, the remaining tiers are not run")
        return [ShutdownTierResult(tier: .appleEvent, outcome: .skipped("cancelled"))]
    }

    private func resetFailed(_ results: [ShutdownTierResult]) -> Bool {
        results.contains { $0.tier == .resetSleepDisabled && $0.isFailure }
    }

    /// The event could not be sent: the Mac sleeps, whether the sudoers rule exists or not. After a
    /// failed reset of SleepDisabled the command may exit 0 and the Mac stay up, so a sleep that
    /// ran is then recorded as one that may not have worked.
    private func sleepInstead(cancellation: ShutdownCancellation, resetFailed: Bool) -> [ShutdownTierResult] {
        guard !cancellation.isCancelled else {
            log.log("shutdown: cancelled, no sleep")
            return [ShutdownTierResult(tier: .sleepNow, outcome: .skipped("cancelled"))]
        }
        log.log("shutdown tier sleepNow: the Apple event could not be used, the Mac sleeps instead")
        let result = runner.run(PowerCommands.sleepNow)
        guard result.succeeded else {
            log.log("shutdown: pmset sleepnow failed (exit \(result.status))")
            return [ShutdownTierResult(tier: .sleepNow, outcome: .failed("exit \(result.status)"))]
        }
        guard resetFailed else { return [ShutdownTierResult(tier: .sleepNow, outcome: .performed)] }
        log.log("shutdown: pmset sleepnow ran but SleepDisabled could not be reset: the Mac may still be awake")
        return [ShutdownTierResult(tier: .sleepNow, outcome: .failed(Self.sleepMayBeBlocked))]
    }
}

/// Logs every tier instead of acting. All tests and agent-run checks use this one.
///
/// Tier 1 goes through the injected power controller (a dry-run one, see `PowerModule`). The other
/// tiers are logged as "dry-run: shutdown tier <tier>: <what would run>" and returned `.loggedOnly`,
/// including the follow-up helper's command line. Nothing is spawned and nothing waits.
public final class DryRunShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging
    public let appPath: String
    public let logPath: String

    public init(power: any PowerControlling, log: any EventLogging, appPath: String = "Last Track.app", logPath: String = "lasttrack.log") {
        self.power = power
        self.log = log
        self.appPath = appPath
        self.logPath = logPath
    }

    public func appleEventPermission() -> AppleEventPermission { .unknown }

    public func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult] {
        var results: [ShutdownTierResult] = []
        log.log("dry-run: shutdown tier resetSleepDisabled")
        do {
            let write = try power.setSleepDisabled(false)
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: write.dryRun ? .loggedOnly : .performed))
        } catch {
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: .failed("\(error)")))
        }
        guard !cancellation.isCancelled else {
            log.log("dry-run: shutdown cancelled, the remaining tiers are not run")
            return results + [ShutdownTierResult(tier: .appleEvent, outcome: .skipped("cancelled"))]
        }

        let helper = PowerCommands.shutdownFallback(delay: Tunables.shutdownFallbackDelay, appPath: appPath, logPath: logPath)
        log.log("dry-run: shutdown tier fallbackHelper (if the consent is granted, spawned detached): /bin/sh -c <fallback script> \(helper.arguments.dropFirst(2).joined(separator: " "))")
        results.append(ShutdownTierResult(tier: .fallbackHelper, outcome: .loggedOnly))
        log.log("dry-run: shutdown tier appleEvent: kAEShutDown to loginwindow")
        results.append(ShutdownTierResult(tier: .appleEvent, outcome: .loggedOnly))

        log.log("dry-run: shutdown tier sleepNow (if the event cannot be sent): \(PowerCommands.sleepNow.commandLine)")
        results.append(ShutdownTierResult(tier: .sleepNow, outcome: .loggedOnly))
        return results
    }
}

/// The one place that picks real or dry-run implementations.
public enum PowerModule {
    public static func controller(dryRun: Bool, paths: LastTrackPaths, log: any EventLogging) -> any PowerControlling {
        guard dryRun else { return SystemPowerController(paths: paths, log: log) }
        // Real, read-only readings; the privilege is assumed rather than probed because the probe
        // runs sudo, which a dry run must not.
        return DryRunPowerController(
            log: log, reader: ProbePowerReader(privilege: .installed), simulatedReadings: paths.simulatedPowerFile)
    }

    /// In dry-run mode a non-dry-run controller is wrapped, so tier 1 can never write for real.
    public static func shutdownExecutor(
        dryRun: Bool, power: any PowerControlling, log: any EventLogging,
        appPath: String = "Last Track.app", logPath: String = "lasttrack.log"
    ) -> any ShutdownExecuting {
        guard dryRun else { return SystemShutdownExecutor(power: power, log: log, appPath: appPath, logPath: logPath) }
        let safe: any PowerControlling = power is DryRunPowerController
            ? power
            : DryRunPowerController(log: log)
        return DryRunShutdownExecutor(power: safe, log: log, appPath: appPath, logPath: logPath)
    }
}
