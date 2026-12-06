import AgentWakeControl
import AgentWakeCore
import AgentWakeScan
import Foundation

// Thin shell around AgentWakeControl.CLI: the command logic lives there so the tests can drive it.
// Without the app, status/agents/wait scan Claude Code's own files through AgentWakeScan.

setvbuf(stdout, nil, _IOLBF, 0)

let paths = AgentWakePaths.current
let scanner = SessionScanner(paths: paths, processes: SystemProcessInspector())

let environment = CLIEnvironment(
    client: ControlClient(socketPath: paths.controlSocket),
    localSnapshot: { scanner.scan() },
    // The app keeps its settings in its own preferences domain; reading it needs no running app.
    settings: { Settings.load(from: UserDefaults(suiteName: AgentWakeVersion.bundleIdentifier) ?? .standard) },
    launchApp: { CLIEnvironment.launchInstalledApp(paths: paths) },
    write: { FileHandle.standardOutput.write(Data($0.utf8)) },
    writeError: { FileHandle.standardError.write(Data($0.utf8)) },
    macOSVersion: {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }())

exit(CLI.run(arguments: Array(CommandLine.arguments.dropFirst()), environment: environment))
