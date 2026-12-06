import AgentWakeCore
import Foundation

/// Real shutdown. Never exercised by tests or agents.
///
/// Owner of AgentWakePower must make `execute()` run, in order:
/// 1. `.resetSleepDisabled`: `power.setSleepDisabled(false)` (the setting survives a reboot);
/// 2. `.appleEvent`: `kAEShutDown` to loginwindow (`{0, kSystemProcess}`), graceful;
/// 3. after `fallbackDelay` seconds, if still running: `.sudoShutdown`
///    (`/usr/bin/sudo -n /sbin/shutdown -h now`) when the sudoers rule exists, else `.sleepNow`
///    (`/usr/bin/pmset sleepnow`), the other one reported `.skipped`.
/// `appleEventPermission()` probes `AEDeterminePermissionToAutomateTarget` with
/// `askUserIfNeeded` false (never prompts) and maps -1743 to `.denied`, -1744 to `.wouldPrompt`.
public final class SystemShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging
    public let fallbackDelay: TimeInterval

    public init(power: any PowerControlling, log: any EventLogging, fallbackDelay: TimeInterval = Tunables.shutdownFallbackDelay) {
        self.power = power
        self.log = log
        self.fallbackDelay = fallbackDelay
    }

    public func appleEventPermission() -> AppleEventPermission {
        // Stub.
        .unknown
    }

    public func execute() async -> [ShutdownTierResult] {
        // Stub: refuses to act until written.
        [ShutdownTierResult(tier: .resetSleepDisabled, outcome: .failed("not implemented"))]
    }
}

/// Logs every tier instead of acting. All tests and agent-run checks use this one.
///
/// Owner of AgentWakePower must keep it free of any system action: it calls the injected
/// (dry-run) power controller for tier 1, logs "dry-run: shutdown tier <tier>" for each tier,
/// and returns `.loggedOnly` for tiers 2 and 3 (`sudoShutdown` or `sleepNow` per `privilege`)
/// without waiting `fallbackDelay`.
public final class DryRunShutdownExecutor: ShutdownExecuting {
    public let power: any PowerControlling
    public let log: any EventLogging

    public init(power: any PowerControlling, log: any EventLogging) {
        self.power = power
        self.log = log
    }

    public func appleEventPermission() -> AppleEventPermission { .unknown }

    public func execute() async -> [ShutdownTierResult] {
        // Stub: logs only.
        log.log("dry-run: shutdown requested")
        return [ShutdownTierResult(tier: .appleEvent, outcome: .loggedOnly)]
    }
}

/// The one place that picks real or dry-run implementations.
public enum PowerModule {
    public static func controller(dryRun: Bool, paths: AgentWakePaths, log: any EventLogging) -> any PowerControlling {
        let system = SystemPowerController(paths: paths, log: log)
        return dryRun ? DryRunPowerController(log: log, reader: system) : system
    }

    public static func shutdownExecutor(dryRun: Bool, power: any PowerControlling, log: any EventLogging) -> any ShutdownExecuting {
        dryRun ? DryRunShutdownExecutor(power: power, log: log) : SystemShutdownExecutor(power: power, log: log)
    }
}
