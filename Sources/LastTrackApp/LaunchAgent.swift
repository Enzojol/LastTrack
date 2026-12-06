import LastTrackCore
import Foundation

/// Where `scripts/install.sh` puts the app, and the LaunchAgent that starts it at login.
enum InstalledApp {
    static func bundle(home: URL) -> URL {
        home.appending(path: "Applications/Last Track.app", directoryHint: .isDirectory)
    }

    static func executable(home: URL) -> URL {
        bundle(home: home).appending(path: "Contents/MacOS/LastTrackApp", directoryHint: .notDirectory)
    }
}

/// `~/Library/LaunchAgents/dev.lasttrack.app.plist`: RunAtLoad, restarted after a crash only,
/// Aqua sessions only. `scripts/install.sh` writes the same keys.
///
/// The footer toggle only writes or removes the file. It never runs `launchctl`: bootstrapping
/// would start a second copy right now, and booting out the agent that launched this very
/// process would kill it. The change takes effect at the next login.
struct LaunchAgentFile: Sendable {
    let url: URL
    let program: URL

    init(paths: LastTrackPaths) {
        url = paths.launchAgentPlist
        program = InstalledApp.executable(home: paths.home)
    }

    var isInstalled: Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    var propertyList: [String: Any] {
        [
            "Label": LastTrackVersion.bundleIdentifier,
            "ProgramArguments": [program.path(percentEncoded: false)],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
    }

    func install() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func remove() throws {
        guard isInstalled else { return }
        try FileManager.default.removeItem(at: url)
    }
}
