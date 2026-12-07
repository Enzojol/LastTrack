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

/// What the system says about the volume a file lives on (`URLResourceValues`). A value it cannot
/// read counts as false: an unknown volume is not a reason to refuse.
struct VolumeTraits: Equatable, Sendable {
    var isReadOnly = false
    var isRemovable = false
    var isEjectable = false

    /// A volume that can go away or never changes: a disk image, a USB stick, a read-only share.
    var cannotStayInPlace: Bool { isReadOnly || isRemovable || isEjectable }

    static let fixed = VolumeTraits()

    /// Read from the system for the volume that holds `url`.
    static func system(for url: URL) -> VolumeTraits {
        let keys: Set<URLResourceKey> = [.volumeIsReadOnlyKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return .fixed }
        return VolumeTraits(
            isReadOnly: values.volumeIsReadOnly ?? false, isRemovable: values.volumeIsRemovable ?? false,
            isEjectable: values.volumeIsEjectable ?? false)
    }
}

/// Why the running copy cannot be a stable login item: launchd could not start it at the next
/// login. A copy in a build folder, on a volume that goes away (a disk image, a removable or
/// read-only volume) or translocated by Gatekeeper is not where it will be found later. A second
/// internal volume is an ordinary place for a home folder and is accepted.
enum LoginItemRefusal: Equatable, Sendable {
    case translocated
    case volume
    case buildFolder

    /// The reason for the running copy, nil when it can be a login item. `volume` tells what the
    /// system says about the volume holding the copy; it is only asked for a path under `/Volumes/`,
    /// the only place another volume is mounted.
    init?(executable: URL, volume: (URL) -> VolumeTraits = VolumeTraits.system(for:)) {
        let path = executable.standardizedFileURL.path(percentEncoded: false)
        if path.contains("/AppTranslocation/") {
            self = .translocated
        } else if path.hasPrefix("/Volumes/"), volume(executable).cannotStayInPlace {
            self = .volume
        } else if path.split(separator: "/").contains(where: { $0 == ".build" || $0 == "build" }) {
            self = .buildFolder
        } else {
            return nil
        }
    }

    var logReason: String {
        switch self {
        case .translocated: "the copy is translocated"
        case .volume: "the copy is on a read-only, removable or ejectable volume, or a disk image"
        case .buildFolder: "the copy is in a build folder"
        }
    }
}

/// `~/Library/LaunchAgents/dev.lasttrack.app.plist`: RunAtLoad, restarted after a crash only,
/// Aqua sessions only. `scripts/install.sh` writes the same keys; only the program differs: here
/// it is the copy that is running.
///
/// The footer toggle only writes or removes the file. It never runs `launchctl`: bootstrapping
/// would start a second copy right now, and booting out the agent that launched this very
/// process would kill it. The change takes effect at the next login.
struct LaunchAgentFile: Sendable {
    /// What the file on disk amounts to for the copy that is running.
    enum State: Equatable, Sendable {
        case absent
        /// Points at the running copy, which exists.
        case current
        /// Points at a program that does not exist (`nil` when the file names none).
        case missingProgram(path: String?)
        /// Points at an existing program that is not the running copy.
        case otherCopy(path: String)
    }

    let url: URL
    let program: URL

    /// The login item of the copy `scripts/install.sh` puts in `~/Applications`.
    init(paths: LastTrackPaths) {
        self.init(paths: paths, program: InstalledApp.executable(home: paths.home))
    }

    init(paths: LastTrackPaths, program: URL) {
        url = paths.launchAgentPlist
        self.program = program
    }

    var fileExists: Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    /// A login item exists, it points at the running copy, and that executable exists.
    var isInstalled: Bool { state == .current }

    var state: State {
        guard fileExists else { return .absent }
        guard let path = programPath else { return .missingProgram(path: nil) }
        guard FileManager.default.isExecutableFile(atPath: path) else { return .missingProgram(path: path) }
        return Self.sameFile(path, program.path(percentEncoded: false)) ? .current : .otherCopy(path: path)
    }

    /// The first `ProgramArguments` entry of the file on disk.
    private var programPath: String? {
        guard let data = try? Data(contentsOf: url),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let arguments = plist["ProgramArguments"] as? [String]
        else { return nil }
        return arguments.first
    }

    private static func sameFile(_ a: String, _ b: String) -> Bool {
        URL(filePath: a).resolvingSymlinksInPath().path(percentEncoded: false)
            == URL(filePath: b).resolvingSymlinksInPath().path(percentEncoded: false)
    }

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
        guard fileExists else { return }
        try FileManager.default.removeItem(at: url)
    }
}
