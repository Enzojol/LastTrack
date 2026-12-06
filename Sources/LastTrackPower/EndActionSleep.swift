import LastTrackCore
import Foundation

/// The end action `sleep` (F1): `pmset sleepnow`, no sudo, no Automation consent. The policy has
/// already released every hold this app owns (`pmset sleepnow` obeys SleepDisabled), and the app
/// runs those releases before this.
public struct SystemSleepExecutor: SystemSleeping {
    public let log: any EventLogging
    public let runner: any CommandRunning

    public init(log: any EventLogging, runner: any CommandRunning = SystemCommandRunner()) {
        self.log = log
        self.runner = runner
    }

    public func sleepNow() async -> ShutdownTierResult {
        log.log("end action sleep: \(PowerCommands.sleepNow.commandLine)")
        let result = runner.run(PowerCommands.sleepNow)
        let outcome: ShutdownTierResult.Outcome =
            if result.succeeded { .performed }
            else if result.timedOut { .failed("timed out") }
            else { .failed("exit \(result.status)") }
        if case .failed(let why) = outcome { log.log("end action sleep failed: \(why)") }
        return ShutdownTierResult(tier: .sleepNow, outcome: outcome)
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
