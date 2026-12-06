import AgentWakeCore
import Foundation

/// Production `ProcessInspecting`.
///
/// Owner of AgentWakeScan must make it:
/// - `isAlive`: `kill(pid, 0) == 0 || errno == EPERM`;
/// - `isClaude`: alive, executable name or path is a Claude Code binary, and when `procStart` is
///   given it matches the process start time formatted like `ps -o lstart=` (pid-reuse guard);
/// - `listProcesses`: every process with pid, parent pid and full argv (libproc / sysctl
///   `KERN_PROCARGS2`, no shell). Unreadable processes are skipped.
public struct SystemProcessInspector: ProcessInspecting {
    public init() {}

    public func isAlive(pid: Int32) -> Bool {
        // Stub.
        false
    }

    public func isClaude(pid: Int32, procStart: String?) -> Bool {
        // Stub.
        false
    }

    public func listProcesses() -> [ProcessEntry] {
        // Stub.
        []
    }
}
