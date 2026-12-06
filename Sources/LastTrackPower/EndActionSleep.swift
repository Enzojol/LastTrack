import LastTrackCore
import Foundation

/// The end action `sleep` (F1): `pmset sleepnow`, no sudo, no Automation consent. The policy has
/// already released every hold this app owns (`pmset sleepnow` obeys SleepDisabled).
///
/// Not written yet: the power lane fills `sleepNow()` (run `PowerCommands.sleepNow` through the
/// command runner and report the outcome). Until then it refuses, so nothing sleeps by surprise.
public struct SystemSleepExecutor: SystemSleeping {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func sleepNow() async -> ShutdownTierResult {
        log.log("sleep: \(LastTrackError.notImplemented("SystemSleepExecutor.sleepNow"))")
        return ShutdownTierResult(tier: .sleepNow, outcome: .failed("not implemented"))
    }
}

/// Dry run: logs the command it would have run.
public struct DryRunSystemSleep: SystemSleeping {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func sleepNow() async -> ShutdownTierResult {
        log.log("dry-run: end action sleep: \(PowerCommands.sleepNow.commandLine)")
        return ShutdownTierResult(tier: .sleepNow, outcome: .loggedOnly)
    }
}

extension PowerModule {
    public static func sleeper(dryRun: Bool, log: any EventLogging) -> any SystemSleeping {
        dryRun ? DryRunSystemSleep(log: log) : SystemSleepExecutor(log: log)
    }
}
