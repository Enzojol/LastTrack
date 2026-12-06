import AgentWakeControl
import AgentWakeCore
import AgentWakeScan
import Foundation

// Thin shell around AgentWakeControl.CLI: the command logic lives there so the tests can drive it.
// Without the app, status/agents/wait scan Claude Code's own files through AgentWakeScan.
// `--dry-run` (or AGENTWAKE_DRY_RUN=1) talks to a dry-run instance only, on its own socket; in dry
// run AGENTWAKE_SUPPORT_DIR and AGENTWAKE_CLAUDE_ROOT point it at that instance's folders.
// The language follows the same rule as the app (`Language`): AGENTWAKE_LANGUAGE, then the app's
// `language` preference, then the user's preferred languages.

let language = Language.bootstrap()
let dryRun = DryRun.isRequested()
let paths = AgentWakePaths.current(dryRun: dryRun)
let scanner = SessionScanner(paths: paths, processes: SystemProcessInspector())

let environment = CLIEnvironment(
    client: ControlClient(socketPath: paths.controlSocket),
    localSnapshot: { scanner.scan() },
    // The app keeps its settings in its own preferences domain; reading it needs no running app.
    // Inside the app bundle (the installed symlink points there) that domain is already `.standard`,
    // and Foundation refuses a suite named after the main bundle.
    settings: {
        let defaults = Bundle.main.bundleIdentifier == AgentWakeVersion.bundleIdentifier
            ? .standard : UserDefaults(suiteName: AgentWakeVersion.bundleIdentifier) ?? .standard
        return Settings.load(from: defaults)
    },
    launchApp: { CLIEnvironment.launchInstalledApp(paths: paths) },
    write: { FileHandle.standardOutput.write(Data($0.utf8)) },
    writeError: { FileHandle.standardError.write(Data($0.utf8)) },
    macOSVersion: {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }(),
    dryRun: dryRun,
    language: language)

exit(CLI.run(arguments: Array(CommandLine.arguments.dropFirst()), environment: environment))
