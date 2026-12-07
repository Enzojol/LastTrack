import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@testable import LastTrackApp

private let installedPath = "Applications/Last Track.app/Contents/MacOS/LastTrackApp"

/// A temporary folder standing for the home folder; everything a test writes lives inside it.
private func makeHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appending(path: "lt-login-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

/// An executable file at `relative` under `folder`, as the program a login item can point at.
@discardableResult
private func makeExecutable(_ relative: String, under folder: URL) throws -> URL {
    let url = folder.appending(path: relative, directoryHint: .notDirectory)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
    return url
}

private func programArguments(of agent: LaunchAgentFile) throws -> [String] {
    let data = try Data(contentsOf: agent.url)
    let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    return try #require(plist["ProgramArguments"] as? [String])
}

// MARK: The plist

@Test func theLoginItemPointsAtTheCopyThatIsRunning() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let userCopy = try makeExecutable(installedPath, under: home)
    let systemCopy = try makeExecutable("system/\(installedPath)", under: home)

    for copy in [userCopy, systemCopy] {
        let agent = LaunchAgentFile(paths: paths, program: copy)
        try agent.install()
        #expect(try programArguments(of: agent) == [copy.path(percentEncoded: false)])
        #expect(agent.state == .current)
        #expect(agent.isInstalled)
    }
}

@Test func theOtherKeysDoNotDependOnTheCopy() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let installed = LaunchAgentFile(paths: paths).propertyList
    let elsewhere = LaunchAgentFile(paths: paths, program: home.appending(path: "somewhere/LastTrackApp")).propertyList
    #expect(Set(installed.keys) == ["Label", "ProgramArguments", "RunAtLoad", "KeepAlive", "LimitLoadToSessionType", "ProcessType"])
    #expect(Set(installed.keys) == Set(elsewhere.keys))
    for key in installed.keys where key != "ProgramArguments" {
        #expect(NSDictionary(dictionary: [key: installed[key] as Any]) == NSDictionary(dictionary: [key: elsewhere[key] as Any]))
    }
    #expect(installed["ProgramArguments"] as? [String] == [home.path(percentEncoded: false) + installedPath])
}

@Test func theInstallScriptWritesTheSameKeys() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let script = try String(contentsOf: root.appending(path: "scripts/install.sh"), encoding: .utf8)
    for key in ["Label", "ProgramArguments", "RunAtLoad", "KeepAlive", "SuccessfulExit", "LimitLoadToSessionType", "ProcessType"] {
        #expect(script.contains("<key>\(key)</key>"))
    }
}

// MARK: What cannot be a login item

@Test func aCopyInApplicationsCanBeALoginItem() {
    #expect(LoginItemRefusal(executable: URL(filePath: "/Applications/Last Track.app/Contents/MacOS/LastTrackApp")) == nil)
    #expect(LoginItemRefusal(executable: URL(filePath: "/Users/me/Applications/Last Track.app/Contents/MacOS/LastTrackApp")) == nil)
}

@Test func aTranslocatedCopyIsRefused() {
    let path = "/private/var/folders/ab/xyz/T/AppTranslocation/6F1B/d/Last Track.app/Contents/MacOS/LastTrackApp"
    #expect(LoginItemRefusal(executable: URL(filePath: path)) == .translocated)
}

private let onAVolume = "/Volumes/Data/Applications/Last Track.app/Contents/MacOS/LastTrackApp"

@Test func aCopyOnASecondInternalVolumeCanBeALoginItem() {
    var asked: [URL] = []
    let refusal = LoginItemRefusal(executable: URL(filePath: onAVolume)) { url in
        asked.append(url)
        return .fixed
    }
    #expect(refusal == nil)
    #expect(asked == [URL(filePath: onAVolume)], "the system is asked about the volume that holds the copy")
}

@Test(arguments: [
    VolumeTraits(isReadOnly: true), VolumeTraits(isRemovable: true), VolumeTraits(isEjectable: true),
    VolumeTraits(isReadOnly: true, isEjectable: true),
])
func aCopyOnAVolumeThatCannotStayInPlaceIsRefused(_ traits: VolumeTraits) {
    #expect(LoginItemRefusal(executable: URL(filePath: onAVolume)) { _ in traits } == .volume)
}

@Test func aCopyOnAMountedDiskImageIsRefused() {
    // A disk image mounts read-only and can be ejected.
    let image = VolumeTraits(isReadOnly: true, isRemovable: false, isEjectable: true)
    let path = "/Volumes/Last Track/Last Track.app/Contents/MacOS/LastTrackApp"
    #expect(LoginItemRefusal(executable: URL(filePath: path)) { _ in image } == .volume)
}

@Test func theVolumeIsOnlyReadForACopyUnderVolumes() {
    let refusal = LoginItemRefusal(executable: URL(filePath: "/Applications/Last Track.app/Contents/MacOS/LastTrackApp")) { _ in
        Issue.record("the volume of a copy outside /Volumes/ is not asked for")
        return VolumeTraits(isReadOnly: true)
    }
    #expect(refusal == nil)
}

@Test func aCopyOnAVolumeInABuildFolderIsStillRefusedAsOne() {
    let path = "/Volumes/Data/Code/LastTrack/.build/debug/LastTrackApp"
    #expect(LoginItemRefusal(executable: URL(filePath: path)) { _ in .fixed } == .buildFolder)
}

@Test func theSystemReportsAnOrdinaryVolumeAsStayingInPlace() throws {
    let url = FileManager.default.temporaryDirectory
    #expect(!VolumeTraits.system(for: url).cannotStayInPlace)
    #expect(VolumeTraits.system(for: URL(filePath: "/nonexistent/path")) == .fixed)
}

@Test func aCopyInABuildFolderIsRefused() {
    #expect(LoginItemRefusal(executable: URL(filePath: "/Users/me/Code/LastTrack/.build/debug/LastTrackApp")) == .buildFolder)
    #expect(LoginItemRefusal(executable: URL(filePath: "/Users/me/Code/LastTrack/.build/arm64-apple-macosx/release/LastTrackApp")) == .buildFolder)
    #expect(LoginItemRefusal(executable: URL(filePath: "/Users/me/Code/LastTrack/build/Last Track.app/Contents/MacOS/LastTrackApp")) == .buildFolder)
}

// MARK: The file on disk

@Test func noFileMeansNoLoginItem() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let agent = LaunchAgentFile(paths: LastTrackPaths(home: home), program: try makeExecutable(installedPath, under: home))
    #expect(agent.state == .absent)
    #expect(!agent.isInstalled)
}

@Test func aFilePointingAtAMissingProgramIsNotALoginItem() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let gone = home.appending(path: "Gone/\(installedPath)")
    try LaunchAgentFile(paths: paths, program: gone).install()
    let running = LaunchAgentFile(paths: paths, program: try makeExecutable(installedPath, under: home))
    #expect(running.state == .missingProgram(path: gone.path(percentEncoded: false)))
    #expect(!running.isInstalled)
}

@Test func aFilePointingAtAnotherCopyIsNotTheRunningCopysLoginItem() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let other = try makeExecutable("other/\(installedPath)", under: home)
    try LaunchAgentFile(paths: paths, program: other).install()
    let running = LaunchAgentFile(paths: paths, program: try makeExecutable(installedPath, under: home))
    #expect(running.state == .otherCopy(path: other.path(percentEncoded: false)))
    #expect(!running.isInstalled)
    #expect(running.fileExists)
    try running.install()
    #expect(running.isInstalled)
}

@Test func anUnreadableFileIsNotALoginItem() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    try FileManager.default.createDirectory(at: paths.launchAgentPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("not a plist".utf8).write(to: paths.launchAgentPlist)
    let agent = LaunchAgentFile(paths: paths, program: try makeExecutable(installedPath, under: home))
    #expect(agent.state == .missingProgram(path: nil))
    #expect(!agent.isInstalled)
    try agent.remove()
    #expect(!agent.fileExists)
}

// MARK: The store

@MainActor
private final class NoCountdown: CountdownPresenting {
    var isVisible: Bool { false }
    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {}
    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {}
    func hide() {}
}

@MainActor
private struct LoginItemHarness {
    let home: URL
    let log = MemoryEventLog()
    let store: AppStore
    var paths: LastTrackPaths { LastTrackPaths(home: home) }

    /// `running` is the executable of the copy this store believes it is; `writes` is the real mode.
    init(
        home: URL, running: URL, writes: Bool = true, existingFile: LaunchAgentFile? = nil,
        volume: @escaping @Sendable (URL) -> VolumeTraits = { _ in .fixed }
    ) throws {
        self.home = home
        try existingFile?.install()
        let power = DryRunPowerController(log: log, privilege: .installed)
        var dependencies = AppDependencies(
            paths: LastTrackPaths(home: home), scan: { .empty(at: Date()) }, power: power,
            shutdown: DryRunShutdownExecutor(power: power, log: log), log: log,
            clock: ManualWallClock(Date(timeIntervalSince1970: 1_800_000_000)), dryRun: true,
            settingsSuite: home.appending(path: "settings").path, writesLaunchAgent: writes)
        dependencies.runningExecutable = running
        dependencies.volumeTraits = volume
        store = AppStore(dependencies: dependencies, countdown: NoCountdown())
    }
}

@MainActor
@Test func turningItOnWritesThePlistForTheRunningCopy() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    for relative in [installedPath, "system/\(installedPath)"] {
        let running = try makeExecutable(relative, under: home)
        let h = try LoginItemHarness(home: home, running: running)
        #expect(!h.store.launchAtLogin)
        h.store.setLaunchAtLogin(true)
        #expect(h.store.launchAtLogin)
        #expect(h.store.popover.launchAtLogin)
        #expect(h.store.popover.loginItemLine == nil)
        #expect(try programArguments(of: LaunchAgentFile(paths: h.paths, program: running)) == [running.path(percentEncoded: false)])
        h.store.setLaunchAtLogin(false)
        #expect(!h.store.launchAtLogin)
        #expect(!FileManager.default.fileExists(atPath: h.paths.launchAgentPlist.path(percentEncoded: false)))
    }
}

@MainActor
@Test func aRefusedSwitchStaysOffAndSaysWhy() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let running = try makeExecutable("Code/LastTrack/.build/debug/LastTrackApp", under: home)
    let h = try LoginItemHarness(home: home, running: running)
    h.store.setLaunchAtLogin(true)
    #expect(!h.store.launchAtLogin)
    #expect(!h.store.popover.launchAtLogin)
    #expect(h.store.popover.loginItemLine == L10n.current.loginItemRefusedLine)
    #expect(!FileManager.default.fileExists(atPath: h.paths.launchAgentPlist.path(percentEncoded: false)))
    #expect(h.log.lines.contains { $0.hasPrefix("login item: refused") })
}

@MainActor
@Test func aCopyOnADiskImageIsRefusedByTheStore() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let running = URL(filePath: "/Volumes/Last Track/Last Track.app/Contents/MacOS/LastTrackApp")
    let h = try LoginItemHarness(
        home: home, running: running, volume: { _ in VolumeTraits(isReadOnly: true, isEjectable: true) })
    h.store.setLaunchAtLogin(true)
    #expect(!h.store.launchAtLogin)
    #expect(h.store.popover.loginItemLine == L10n.current.loginItemRefusedLine)
    #expect(h.log.lines.contains { $0.hasPrefix("login item: refused") })
    #expect(!FileManager.default.fileExists(atPath: h.paths.launchAgentPlist.path(percentEncoded: false)))
}

@MainActor
@Test func aCopyOnASecondInternalVolumeIsNotRefusedByTheStore() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let running = URL(filePath: "/Volumes/Data/Applications/Last Track.app/Contents/MacOS/LastTrackApp")
    let h = try LoginItemHarness(home: home, running: running)
    h.store.setLaunchAtLogin(true)
    #expect(h.store.popover.loginItemLine == nil)
    #expect(!h.log.lines.contains { $0.hasPrefix("login item: refused") })
}

@MainActor
@Test func aRefusedSwitchLeavesAnExistingFileAlone() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let installed = try makeExecutable(installedPath, under: home)
    let running = try makeExecutable("AppTranslocation/6F1B/d/Last Track.app/Contents/MacOS/LastTrackApp", under: home)
    let h = try LoginItemHarness(
        home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: installed))
    #expect(!h.store.launchAtLogin, "the file points at another copy")
    h.store.setLaunchAtLogin(true)
    #expect(!h.store.launchAtLogin)
    #expect(try programArguments(of: LaunchAgentFile(paths: paths, program: installed)) == [installed.path(percentEncoded: false)])
}

@MainActor
@Test func aDryRunKeepsItsLogOnlySwitchWhateverTheFolder() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let running = try makeExecutable("Code/LastTrack/.build/debug/LastTrackApp", under: home)
    let h = try LoginItemHarness(home: home, running: running, writes: false)
    h.store.setLaunchAtLogin(true)
    #expect(h.store.launchAtLogin)
    #expect(h.store.popover.loginItemLine == nil)
    #expect(!FileManager.default.fileExists(atPath: h.paths.launchAgentPlist.path(percentEncoded: false)))
}

@MainActor
@Test func aStalePlistReadsAsOffAndTurningItOnRewritesIt() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let gone = home.appending(path: "Gone/\(installedPath)")
    let running = try makeExecutable("system/\(installedPath)", under: home)
    let h = try LoginItemHarness(home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: gone))
    #expect(!h.store.launchAtLogin)
    #expect(!h.store.popover.launchAtLogin)
    h.store.setLaunchAtLogin(true)
    #expect(h.store.launchAtLogin)
    #expect(try programArguments(of: LaunchAgentFile(paths: paths, program: running)) == [running.path(percentEncoded: false)])
}

@MainActor
@Test func aPlistForAnotherCopyReadsAsOffAndTurningItOnRewritesIt() throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let other = try makeExecutable(installedPath, under: home)
    let running = try makeExecutable("system/\(installedPath)", under: home)
    let h = try LoginItemHarness(home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: other))
    #expect(!h.store.launchAtLogin)
    h.store.setLaunchAtLogin(true)
    #expect(h.store.launchAtLogin)
    #expect(try programArguments(of: LaunchAgentFile(paths: paths, program: running)) == [running.path(percentEncoded: false)])
}

@MainActor
@Test func doctorNamesWhereTheLoginItemPoints() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = LastTrackPaths(home: home)
    let t = L10n.current
    let running = try makeExecutable("system/\(installedPath)", under: home)

    let gone = home.appending(path: "Gone/\(installedPath)")
    var h = try LoginItemHarness(home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: gone))
    var doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.loginItem == .disabled)
    #expect(doctor.notes.contains(t.loginItemMissingNote(path: gone.path(percentEncoded: false))))

    let other = try makeExecutable(installedPath, under: home)
    h = try LoginItemHarness(home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: other))
    doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains(t.loginItemOtherCopyNote(path: other.path(percentEncoded: false))))

    h = try LoginItemHarness(home: home, running: running, existingFile: LaunchAgentFile(paths: paths, program: running))
    doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.loginItem == .enabled)
    #expect(!doctor.notes.contains { $0.contains(home.path(percentEncoded: false)) })
    #expect(!doctor.notes.contains(t.notInstalledCopyNote))
}

@MainActor
@Test func doctorSaysWhenThisCopyCannotBeALoginItem() async throws {
    let home = try makeHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let running = try makeExecutable("Code/LastTrack/build/Last Track.app/Contents/MacOS/LastTrackApp", under: home)
    let h = try LoginItemHarness(home: home, running: running)
    let doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains(L10n.current.notInstalledCopyNote))
}
