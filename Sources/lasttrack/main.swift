import LastTrackControl
import LastTrackCore
import LastTrackScan
import Foundation

// Thin shell around LastTrackControl.CLI: the command logic lives there so the tests can drive it.
// Without the app, status/agents/wait scan Claude Code's own files through LastTrackScan, with the
// same providers as the app (extra Claude folders, Codex, process-only agents) and the settings
// that steer them.
// `--dry-run` (or LASTTRACK_DRY_RUN=1) talks to a dry-run instance only, on its own socket; in dry
// run LASTTRACK_SUPPORT_DIR and LASTTRACK_CLAUDE_ROOT point it at that instance's folders.
// The language follows the same rule as the app (`Language`): LASTTRACK_LANGUAGE, then the app's
// `language` preference, then the user's preferred languages.

let language = Language.bootstrap()
let dryRun = DryRun.isRequested()
let paths = LastTrackPaths.current(dryRun: dryRun)
let agentScan = AgentScan(paths: paths, processes: SystemProcessInspector())

// The app keeps its settings in its own preferences domain; reading it needs no running app.
// Inside the app bundle (the installed symlink points there) that domain is already `.standard`,
// and Foundation refuses a suite named after the main bundle.
@Sendable func loadSettings() -> Settings {
    let defaults = Bundle.main.bundleIdentifier == LastTrackVersion.bundleIdentifier
        ? .standard : UserDefaults(suiteName: LastTrackVersion.bundleIdentifier) ?? .standard
    return Settings.load(from: defaults)
}

let environment = CLIEnvironment(
    client: ControlClient(socketPath: paths.controlSocket),
    localSnapshot: { agentScan.scan(loadSettings().scanSettings) },
    settings: { loadSettings() },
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
