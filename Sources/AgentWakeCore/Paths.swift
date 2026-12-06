import Foundation

/// Every file location the app touches, derived from an injectable home folder so tests can
/// point the whole app at a temporary directory.
public struct AgentWakePaths: Equatable, Sendable {
    public var home: URL
    /// Claude Code state folder, `~/.claude` unless overridden.
    public var claudeDirectory: URL

    public init(home: URL, claudeDirectory: URL? = nil) {
        self.home = home
        self.claudeDirectory = claudeDirectory ?? home.appending(path: ".claude", directoryHint: .isDirectory)
    }

    /// The real user's paths.
    public static var current: AgentWakePaths {
        AgentWakePaths(home: URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory))
    }

    // MARK: Claude Code (read only)

    /// `<pid>.json` files live here. Glob `*.json` only: the sibling `.key` files must never be read.
    public var claudeSessions: URL { claudeDirectory.appending(path: "sessions", directoryHint: .isDirectory) }
    /// `<project>/<sessionId>.jsonl` and `<project>/<sessionId>/subagents/...`.
    public var claudeProjects: URL { claudeDirectory.appending(path: "projects", directoryHint: .isDirectory) }

    public func sessionFile(pid: Int32) -> URL {
        claudeSessions.appending(path: "\(pid).json", directoryHint: .notDirectory)
    }

    /// Claude Code names a project folder after its cwd with `/` and `.` replaced by `-`.
    public static func projectFolderName(forCwd cwd: String) -> String {
        String(cwd.map { $0 == "/" || $0 == "." ? "-" : $0 })
    }

    public func projectFolder(forCwd cwd: String) -> URL {
        claudeProjects.appending(path: Self.projectFolderName(forCwd: cwd), directoryHint: .isDirectory)
    }

    // MARK: AgentWake's own files

    public var applicationSupport: URL {
        home.appending(path: "Library/Application Support/AgentWake", directoryHint: .isDirectory)
    }
    /// Unix socket of the control protocol (mode 0600, folder 0700).
    public var controlSocket: URL { applicationSupport.appending(path: "control.sock", directoryHint: .notDirectory) }
    /// Present while AgentWake owns `SleepDisabled = 1`, so only what we set is ever reset.
    public var sleepDisabledOwnershipFlag: URL {
        applicationSupport.appending(path: "sleep-disabled-owned", directoryHint: .notDirectory)
    }
    public var logsDirectory: URL { home.appending(path: "Library/Logs/AgentWake", directoryHint: .isDirectory) }
    public var logFile: URL { logsDirectory.appending(path: "agentwake.log", directoryHint: .notDirectory) }
    public var launchAgentPlist: URL {
        home.appending(path: "Library/LaunchAgents/\(AgentWakeVersion.bundleIdentifier).plist", directoryHint: .notDirectory)
    }

    /// System file installed through the single administrator prompt. Never written directly.
    public static let sudoersFile = URL(filePath: "/etc/sudoers.d/agentwake", directoryHint: .notDirectory)
}
