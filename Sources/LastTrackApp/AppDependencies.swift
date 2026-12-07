import LastTrackCore
import LastTrackPower
import LastTrackScan
import Foundation

/// Everything the store talks to, injected so a dry-run or test configuration is one value.
struct AppDependencies: Sendable {
    var paths: LastTrackPaths
    /// Runs off the main actor. Production: `SessionScanner.scan()`.
    var scan: @Sendable () -> Snapshot
    var power: any PowerControlling
    var shutdown: any ShutdownExecuting
    /// Finds and stops the shutdown follow-up helper. Production: `SystemHelperProcesses`.
    var helpers: any HelperProcessControlling = SystemHelperProcesses()
    /// Opens the Automation consent dialog at arm time, real mode only. Tests inject a fake.
    var consent: any AutomationConsentRequesting = NoAutomationConsent()
    var log: any EventLogging
    var clock: any WallClock
    var dryRun: Bool
    /// `UserDefaults` suite for the settings; nil means `.standard`.
    var settingsSuite: String?
    /// Writes the LaunchAgent for real; false only logs, as every other system action in dry run.
    var writesLaunchAgent: Bool
    /// Agents beside Claude Code's (Codex, process-only, extra Claude folders), merged into each
    /// scan by `AgentScanComposer` with the current `Settings.scanSettings`.
    var agentProviders: [any AgentProviding] = []
    /// The end action `sleep`.
    var sleeper: any SystemSleeping = RecordingSystemSleep()
    /// `Settings.keepDisplayOn`.
    var displayHold: any DisplayHolding = RecordingDisplayHold()
    /// `Settings.lockOnLidClose`. Tests inject a recorder; nothing but the owner ever runs the real one.
    var screenLocker: any ScreenLocking = RecordingScreenLocker()
    /// System notifications.
    var notifier: any Notifying = RecordingNotifier(authorization: .unavailable)
    /// A click on a session row.
    var activator: any ApplicationActivating = RecordingApplicationActivator()
    /// When the Mac booted: a `LidHoldRecord` from an earlier boot is ignored.
    var bootTime: @Sendable () -> Date? = { SystemBoot.time() }
    /// A language chosen in Settings becomes the process language. Off in tests, which share one.
    var appliesLanguage = false
    /// The executable of the copy that is running: what the login item must point at.
    var runningExecutable: URL = Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0])
    /// What the system says about the volume holding a file, for `LoginItemRefusal`.
    var volumeTraits: @Sendable (URL) -> VolumeTraits = VolumeTraits.system(for:)

    /// Production wiring; `dryRun` swaps every system action for a log line.
    static func live(dryRun: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> AppDependencies {
        let paths = LastTrackPaths.current(dryRun: dryRun, environment: environment)
        let log = FileEventLog(url: paths.logFile, echoToStandardError: dryRun)
        for key in LastTrackPaths.ignoredOverrides(dryRun: dryRun, environment: environment) {
            log.log("launch: \(key) ignored, it is honoured only with --dry-run")
        }
        if dryRun {
            log.log("launch: dry run, Claude folder \(paths.claudeDirectory.path(percentEncoded: false)), support folder \(paths.applicationSupport.path(percentEncoded: false))")
        }
        let power = PowerModule.controller(dryRun: dryRun, paths: paths, log: log)
        let inspector = SystemProcessInspector()
        let clock = SystemWallClock()
        let scanner = SessionScanner(paths: paths, processes: inspector, clock: clock)
        return AppDependencies(
            paths: paths,
            scan: { scanner.scan() },
            power: power,
            shutdown: PowerModule.shutdownExecutor(
                dryRun: dryRun, power: power, log: log, appPath: reopenPath(paths: paths),
                logPath: paths.logFile.path(percentEncoded: false)),
            consent: dryRun ? DryRunAutomationConsent(log: log) : LoginwindowAutomationConsent(),
            log: log,
            clock: clock,
            dryRun: dryRun,
            settingsSuite: settingsSuite(dryRun: dryRun, paths: paths),
            writesLaunchAgent: !dryRun,
            agentProviders: StandardAgentProviders.make(
                paths: paths, processes: inspector, clock: clock, sharingTableWith: scanner),
            sleeper: PowerModule.sleeper(dryRun: dryRun, log: log),
            displayHold: PowerModule.displayHold(dryRun: dryRun, log: log),
            screenLocker: PowerModule.screenLocker(dryRun: dryRun, log: log),
            notifier: dryRun ? LoggingNotifier(log: log) : SystemNotifier(),
            activator: dryRun ? LoggingApplicationActivator(log: log) : SystemApplicationActivator(),
            appliesLanguage: true)
    }

    /// The bundle the shutdown follow-up reopens: this one when it is an app bundle, else the
    /// installed copy.
    static func reopenPath(paths: LastTrackPaths, bundle: URL = Bundle.main.bundleURL) -> String {
        let url = bundle.pathExtension == "app" ? bundle : InstalledApp.bundle(home: paths.home)
        return url.path(percentEncoded: false)
    }

    /// The real settings live in the `dev.lasttrack.app` domain, which is also where the CLI reads
    /// `waitingPatience` without the app. A dry run keeps its own domain so switching lid-awake on
    /// in a test never carries over to the installed app; with `LASTTRACK_SUPPORT_DIR` its store is
    /// a plist inside that folder instead.
    static func settingsSuite(
        dryRun: Bool, paths: LastTrackPaths? = nil, mainBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> String? {
        if dryRun { return paths?.overriddenSettingsSuite ?? LastTrackVersion.bundleIdentifier + ".dry-run" }
        // A suite named after the app's own bundle id is refused by Foundation; it is `.standard` then.
        return mainBundleIdentifier == LastTrackVersion.bundleIdentifier ? nil : LastTrackVersion.bundleIdentifier
    }
}

/// Default for configurations that must never ask: answers unknown, shows nothing.
struct NoAutomationConsent: AutomationConsentRequesting {
    func requestConsent() -> AppleEventPermission { .unknown }
}
