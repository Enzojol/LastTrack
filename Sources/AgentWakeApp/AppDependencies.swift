import AgentWakeCore
import AgentWakePower
import AgentWakeScan
import Foundation

/// Everything the store talks to, injected so a dry-run or test configuration is one value.
struct AppDependencies: Sendable {
    var paths: AgentWakePaths
    /// Runs off the main actor. Production: `SessionScanner.scan()`.
    var scan: @Sendable () -> Snapshot
    var power: any PowerControlling
    var shutdown: any ShutdownExecuting
    var log: any EventLogging
    var clock: any WallClock
    var dryRun: Bool
    /// `UserDefaults` suite for the settings; nil means `.standard`.
    var settingsSuite: String?
    /// Writes the LaunchAgent for real; false only logs, as every other system action in dry run.
    var writesLaunchAgent: Bool

    /// Production wiring; `dryRun` swaps every system action for a log line.
    static func live(dryRun: Bool) -> AppDependencies {
        let paths = AgentWakePaths.current
        let log = FileEventLog(url: paths.logFile, echoToStandardError: dryRun)
        let power = PowerModule.controller(dryRun: dryRun, paths: paths, log: log)
        let scanner = SessionScanner(paths: paths, processes: SystemProcessInspector())
        return AppDependencies(
            paths: paths,
            scan: { scanner.scan() },
            power: power,
            shutdown: PowerModule.shutdownExecutor(dryRun: dryRun, power: power, log: log),
            log: log,
            clock: SystemWallClock(),
            dryRun: dryRun,
            settingsSuite: settingsSuite(dryRun: dryRun),
            writesLaunchAgent: !dryRun)
    }

    /// The real settings live in the `com.agentwake.app` domain, which is also where the CLI reads
    /// `waitingPatience` without the app. A dry run keeps its own domain so switching lid-awake on
    /// in a test never carries over to the installed app.
    static func settingsSuite(dryRun: Bool, mainBundleIdentifier: String? = Bundle.main.bundleIdentifier) -> String? {
        if dryRun { return AgentWakeVersion.bundleIdentifier + ".dry-run" }
        // A suite named after the app's own bundle id is refused by Foundation; it is `.standard` then.
        return mainBundleIdentifier == AgentWakeVersion.bundleIdentifier ? nil : AgentWakeVersion.bundleIdentifier
    }
}
