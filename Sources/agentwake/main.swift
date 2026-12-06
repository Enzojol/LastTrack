import AgentWakeControl
import AgentWakeCore
import AgentWakePower
import AgentWakeScan
import Foundation

// Owner of the CLI must implement SPEC.md "Control":
//   agentwake status [--json]       StatusReport from the app, else scan locally with
//                                   SessionScanner(paths: .current, processes: SystemProcessInspector())
//                                   and print StatusReport(app: .notRunning, ...)
//   agentwake agents [--json]       the report's sessions and waiting lists only
//   agentwake awake on|off [--always]
//   agentwake shutdown arm [--grace <seconds>] | disarm | cancel
//   agentwake wait [--timeout <seconds>]   poll until !WorkRule.isWorkPresent, exit 0
//   agentwake doctor
// --json prints exactly one line from ControlWire.encodeLine. Human output is French.
// Switch commands go through ControlClient(socketPath: AgentWakePaths.current.controlSocket);
// when unreachable, start the installed app and retry, else exit CLIExitCode.appUnreachable.
// Exit codes: CLIExitCode (0 ok, 1 app unreachable, 2 usage, 3 refused, see ControlErrorCode.exitCode).

let usage = """
    usage: agentwake status [--json]
           agentwake agents [--json]
           agentwake awake on|off [--always]
           agentwake shutdown arm [--grace <secondes>] | disarm | cancel
           agentwake wait [--timeout <secondes>]
           agentwake doctor
           agentwake --version

    """

let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case "--version", "version":
    print("agentwake \(AgentWakeVersion.current)")
    exit(CLIExitCode.ok.rawValue)
case "status", "agents", "awake", "shutdown", "wait", "doctor":
    FileHandle.standardError.write(Data("agentwake : commande pas encore disponible.\n".utf8))
    exit(CLIExitCode.appUnreachable.rawValue)
default:
    FileHandle.standardError.write(Data(usage.utf8))
    exit(CLIExitCode.usage.rawValue)
}
