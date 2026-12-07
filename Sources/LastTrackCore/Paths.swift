import Foundation

/// Every file location the app touches, derived from an injectable home folder so tests can
/// point the whole app at a temporary directory.
public struct LastTrackPaths: Equatable, Sendable {
    public var home: URL
    /// Claude Code state folder, `~/.claude` unless overridden.
    public var claudeDirectory: URL
    /// A dry-run instance names every per-instance file differently (socket, lock, ownership flags,
    /// shutdown marker, log), so it can run next to the real app without answering for it.
    public var dryRun: Bool
    /// Replaces `~/Library/Application Support/LastTrack` (and the log folder) when set.
    public var supportDirectoryOverride: URL?
    /// Codex's default state folder, `~/.codex`, unless overridden in dry run. Read only.
    public var codexDirectory: URL
    /// The folder `CODEX_HOME` names in this process's own environment, when set. Scanned beside
    /// `codexDirectory`; the Codex folders of other processes are read from their environments.
    public var codexEnvironmentDirectory: URL?

    public init(
        home: URL, claudeDirectory: URL? = nil, dryRun: Bool = false, supportDirectory: URL? = nil,
        codexDirectory: URL? = nil, codexEnvironmentDirectory: URL? = nil
    ) {
        self.home = home
        self.codexDirectory = codexDirectory ?? home.appending(path: ".codex", directoryHint: .isDirectory)
        self.codexEnvironmentDirectory = codexEnvironmentDirectory
        self.claudeDirectory = claudeDirectory ?? home.appending(path: ".claude", directoryHint: .isDirectory)
        self.dryRun = dryRun
        supportDirectoryOverride = supportDirectory
    }

    /// The real user's paths, real mode.
    public static var current: LastTrackPaths { current(dryRun: false, environment: [:]) }

    /// Folder scanned instead of `~/.claude`. Honoured only in dry run.
    public static let claudeRootOverrideKey = "LASTTRACK_CLAUDE_ROOT"
    /// Folder holding the socket, flags, settings and log. Honoured only in dry run.
    public static let supportDirectoryOverrideKey = "LASTTRACK_SUPPORT_DIR"
    /// Folder read instead of Codex's own. Honoured only in dry run.
    public static let codexRootOverrideKey = "LASTTRACK_CODEX_ROOT"
    /// Codex's own variable for its folder, honoured in every mode (it is where Codex writes).
    public static let codexHomeKey = "CODEX_HOME"

    /// The real user's paths for this mode. The two environment overrides apply only in dry run:
    /// a real instance must never be pointed away from the files the installed app uses.
    public static func current(
        dryRun: Bool, environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> LastTrackPaths {
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let codexHome = overrideURL(environment[codexHomeKey])
        guard dryRun else { return LastTrackPaths(home: home, codexEnvironmentDirectory: codexHome) }
        // A dry run pointed at another Codex folder replaces the default one and ignores `CODEX_HOME`.
        let codexRoot = overrideURL(environment[codexRootOverrideKey])
        return LastTrackPaths(
            home: home,
            claudeDirectory: overrideURL(environment[claudeRootOverrideKey]),
            dryRun: true,
            supportDirectory: overrideURL(environment[supportDirectoryOverrideKey]),
            codexDirectory: codexRoot,
            codexEnvironmentDirectory: codexRoot == nil ? codexHome : nil)
    }

    /// The overrides present in `environment` that this mode ignores (all of them in real mode).
    public static func ignoredOverrides(dryRun: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        guard !dryRun else { return [] }
        return [claudeRootOverrideKey, supportDirectoryOverrideKey, codexRootOverrideKey]
            .filter { overrideURL(environment[$0]) != nil }
    }

    private static func overrideURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        return URL(filePath: expanded, directoryHint: .isDirectory)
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

    // MARK: Codex (read only)

    /// `YYYY/MM/DD/rollout-*.jsonl` files live under this folder.
    public var codexSessions: URL { codexDirectory.appending(path: "sessions", directoryHint: .isDirectory) }

    // MARK: Last Track's own files

    public var applicationSupport: URL {
        supportDirectoryOverride
            ?? home.appending(path: "Library/Application Support/LastTrack", directoryHint: .isDirectory)
    }

    /// "-dry-run" in dry run, empty otherwise: appended to every per-instance file name.
    private var instanceSuffix: String { dryRun ? "-dry-run" : "" }

    /// Unix socket of the control protocol (mode 0600, folder 0700).
    public var controlSocket: URL {
        applicationSupport.appending(path: "control\(instanceSuffix).sock", directoryHint: .notDirectory)
    }
    /// Held by the instance that owns `controlSocket`.
    public var controlLock: URL {
        applicationSupport.appending(path: "control\(instanceSuffix).lock", directoryHint: .notDirectory)
    }
    /// Legacy single ownership flag (before per-owner flags); migrated away at launch.
    public var sleepDisabledOwnershipFlag: URL {
        applicationSupport.appending(path: "sleep-disabled-owned\(instanceSuffix)", directoryHint: .notDirectory)
    }
    /// Name prefix of the per-owner flags `sleep-disabled-owned.<id>`, one per acquire, each
    /// watched by its own watchdog. Present while Last Track owns `SleepDisabled = 1`, so only what
    /// we set is ever reset.
    public var ownershipFlagPrefix: String { "sleep-disabled-owned\(instanceSuffix)." }

    public func ownershipFlag(id: String) -> URL {
        applicationSupport.appending(path: ownershipFlagPrefix + id, directoryHint: .notDirectory)
    }

    /// Touched on every tick while Last Track owns `SleepDisabled = 1`. A watchdog that finds it
    /// too old takes the app for frozen and releases the hold.
    public var sleepDisabledHeartbeat: URL {
        applicationSupport.appending(path: "sleep-disabled-heartbeat\(instanceSuffix)", directoryHint: .notDirectory)
    }

    /// Every ownership flag of this mode on disk, the legacy one included.
    public func existingOwnershipFlags() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: applicationSupport.path(percentEncoded: false))) ?? []
        let legacy = sleepDisabledOwnershipFlag.lastPathComponent
        return names
            .filter { $0 == legacy || $0.hasPrefix(ownershipFlagPrefix) }
            .sorted()
            .map { applicationSupport.appending(path: $0, directoryHint: .notDirectory) }
    }
    /// The lid-closed hold's running count (`LidHoldRecord`), so a crash relaunch keeps the time limit.
    public var lidHoldRecord: URL {
        applicationSupport.appending(path: "lid-hold\(instanceSuffix).json", directoryHint: .notDirectory)
    }
    /// Written when a shutdown fires; holds the time and the follow-up helper's pid.
    public var shutdownPendingMarker: URL {
        applicationSupport.appending(path: "shutdown-pending\(instanceSuffix)", directoryHint: .notDirectory)
    }
    /// Settings store of a dry run whose support folder is overridden, as an absolute-path
    /// `UserDefaults` suite; nil otherwise.
    public var overriddenSettingsSuite: String? {
        guard dryRun, let folder = supportDirectoryOverride else { return nil }
        return folder.appending(path: "settings", directoryHint: .notDirectory).path(percentEncoded: false)
    }
    /// Dry run only: a small JSON object whose keys (`lidClosed`, `onBattery`, `batteryPercent`,
    /// `thermal`, `externalDisplayConnected`, `batteryUnreadable`) replace the live readings, so the
    /// lid, battery and heat rules can be walked through without closing the lid or draining the
    /// battery. Nil in real mode: a real instance always reads the hardware.
    public var simulatedPowerFile: URL? {
        guard dryRun else { return nil }
        return applicationSupport.appending(path: "simulated-power.json", directoryHint: .notDirectory)
    }
    public var logsDirectory: URL {
        supportDirectoryOverride ?? home.appending(path: "Library/Logs/LastTrack", directoryHint: .isDirectory)
    }
    /// `lasttrack-dry-run.log` in dry run, so a dry run never appends to or rotates the real log.
    public var logFile: URL { logsDirectory.appending(path: "lasttrack\(instanceSuffix).log", directoryHint: .notDirectory) }
    public var launchAgentPlist: URL {
        home.appending(path: "Library/LaunchAgents/\(LastTrackVersion.bundleIdentifier).plist", directoryHint: .notDirectory)
    }

    /// System file installed through the single administrator prompt. Never written directly.
    public static let sudoersFile = URL(filePath: "/etc/sudoers.d/lasttrack", directoryHint: .notDirectory)
}
