import AgentWakeCore
import Foundation

/// The wait between the graceful request and the forced tier, injected so tests run it on a fake clock.
public protocol ShutdownPausing: Sendable {
    func pause(seconds: TimeInterval) async
}

public struct TaskPausing: ShutdownPausing {
    public init() {}
    public func pause(seconds: TimeInterval) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// Real shutdown. Never exercised by tests or agents.
///
/// `execute()` runs, in order:
/// 1. `.resetSleepDisabled`: `power.setSleepDisabled(false)` (the setting survives a reboot);
/// 2. `.appleEvent`: `kAEShutDown` to loginwindow, graceful;
/// 3. after `fallbackDelay` seconds, if still running: `.sudoShutdown`
///    (`/usr/bin/sudo -n /sbin/shutdown -h now`) when the sudoers rule exists, else `.sleepNow`
///    (`/usr/bin/pmset sleepnow`). If the sudo tier fails, sleepnow is tried rather than leaving
///    the Mac running; a tier not tried is reported `.skipped`.
/// A failed Apple event goes straight to tier 3 instead of waiting. A cancelled task stops before
/// tier 3, so cancelling never turns into a forced shutdown.
public final class SystemShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging
    public let fallbackDelay: TimeInterval
    public let runner: any CommandRunning
    public let appleEvents: any ShutdownAppleEventSending
    public let pauser: any ShutdownPausing

    public convenience init(power: any PowerControlling, log: any EventLogging, fallbackDelay: TimeInterval = Tunables.shutdownFallbackDelay) {
        self.init(
            power: power, log: log, fallbackDelay: fallbackDelay, runner: SystemCommandRunner(),
            appleEvents: LoginwindowShutdownEvent(), pauser: TaskPausing()
        )
    }

    public init(
        power: any PowerControlling, log: any EventLogging, fallbackDelay: TimeInterval,
        runner: any CommandRunning, appleEvents: any ShutdownAppleEventSending, pauser: any ShutdownPausing
    ) {
        self.power = power
        self.log = log
        self.fallbackDelay = fallbackDelay
        self.runner = runner
        self.appleEvents = appleEvents
        self.pauser = pauser
    }

    public func appleEventPermission() -> AppleEventPermission { appleEvents.permission() }

    public func execute() async -> [ShutdownTierResult] {
        var results: [ShutdownTierResult] = []

        log.log("shutdown tier resetSleepDisabled")
        do {
            let write = try power.setSleepDisabled(false)
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: write.actual ? .failed("SleepDisabled still 1") : .performed))
        } catch {
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: .failed("\(error)")))
        }

        log.log("shutdown tier appleEvent")
        var eventSent = false
        do {
            try appleEvents.sendShutdown()
            eventSent = true
            results.append(ShutdownTierResult(tier: .appleEvent, outcome: .performed))
        } catch {
            log.log("shutdown Apple event failed: \(error)")
            results.append(ShutdownTierResult(tier: .appleEvent, outcome: .failed("\(error)")))
        }

        if eventSent {
            await pauser.pause(seconds: fallbackDelay)
        }
        if Task.isCancelled {
            log.log("shutdown cancelled before the forced tier")
            results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .skipped("cancelled")))
            results.append(ShutdownTierResult(tier: .sleepNow, outcome: .skipped("cancelled")))
            return results
        }

        if power.privilegeStatus() == .installed {
            log.log("still running: shutdown tier sudoShutdown")
            let result = runner.run(PowerCommands.sudoShutdown)
            if result.timedOut {
                // The shutdown may be under way: never retried, and nothing else is tried after it.
                log.log("sudo shutdown timed out, not retried")
                results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .failed("timeout")))
                results.append(ShutdownTierResult(tier: .sleepNow, outcome: .skipped("sudo shutdown timed out")))
                return results
            }
            if result.succeeded {
                results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .performed))
                results.append(ShutdownTierResult(tier: .sleepNow, outcome: .skipped("sudo shutdown accepted")))
                return results
            }
            results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .failed("exit \(result.status)")))
        } else {
            results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .skipped("sudoers rule missing")))
        }

        log.log("still running: shutdown tier sleepNow")
        let result = runner.run(PowerCommands.sleepNow)
        results.append(ShutdownTierResult(tier: .sleepNow, outcome: result.succeeded ? .performed : .failed("exit \(result.status)")))
        return results
    }
}

/// Logs every tier instead of acting. All tests and agent-run checks use this one.
///
/// Tier 1 goes through the injected power controller (a dry-run one, see `PowerModule`); tiers 2
/// and 3 are logged as "dry-run: shutdown tier <tier>: <what would run>" and returned `.loggedOnly`
/// (`sudoShutdown` or `sleepNow` per the controller's privilege) without waiting `fallbackDelay`.
public final class DryRunShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging

    public init(power: any PowerControlling, log: any EventLogging) {
        self.power = power
        self.log = log
    }

    public func appleEventPermission() -> AppleEventPermission { .unknown }

    public func execute() async -> [ShutdownTierResult] {
        var results: [ShutdownTierResult] = []
        log.log("dry-run: shutdown tier resetSleepDisabled")
        do {
            let write = try power.setSleepDisabled(false)
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: write.dryRun ? .loggedOnly : .performed))
        } catch {
            results.append(ShutdownTierResult(tier: .resetSleepDisabled, outcome: .failed("\(error)")))
        }

        log.log("dry-run: shutdown tier appleEvent: kAEShutDown to loginwindow")
        results.append(ShutdownTierResult(tier: .appleEvent, outcome: .loggedOnly))

        if power.privilegeStatus() == .installed {
            log.log("dry-run: shutdown tier sudoShutdown: \(PowerCommands.sudoShutdown.commandLine)")
            results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .loggedOnly))
            results.append(ShutdownTierResult(tier: .sleepNow, outcome: .skipped("sudo shutdown would be used")))
        } else {
            log.log("dry-run: shutdown tier sleepNow: \(PowerCommands.sleepNow.commandLine)")
            results.append(ShutdownTierResult(tier: .sudoShutdown, outcome: .skipped("sudoers rule missing")))
            results.append(ShutdownTierResult(tier: .sleepNow, outcome: .loggedOnly))
        }
        return results
    }
}

/// The one place that picks real or dry-run implementations.
public enum PowerModule {
    public static func controller(dryRun: Bool, paths: AgentWakePaths, log: any EventLogging) -> any PowerControlling {
        guard dryRun else { return SystemPowerController(paths: paths, log: log) }
        // Real, read-only readings; the privilege is assumed rather than probed because the probe
        // runs sudo, which a dry run must not.
        return DryRunPowerController(log: log, reader: ProbePowerReader(privilege: .installed))
    }

    /// In dry-run mode a non-dry-run controller is wrapped, so tier 1 can never write for real.
    public static func shutdownExecutor(dryRun: Bool, power: any PowerControlling, log: any EventLogging) -> any ShutdownExecuting {
        guard dryRun else { return SystemShutdownExecutor(power: power, log: log) }
        let safe: any PowerControlling = power is DryRunPowerController
            ? power
            : DryRunPowerController(log: log)
        return DryRunShutdownExecutor(power: safe, log: log)
    }
}
