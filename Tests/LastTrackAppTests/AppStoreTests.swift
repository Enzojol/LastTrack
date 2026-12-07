import LastTrackControl
import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@testable import LastTrackApp

/// Snapshot source the tests change between ticks.
private final class SnapshotBox: Sendable {
    private let value: Locked<Snapshot>
    init(_ snapshot: Snapshot) { value = Locked(snapshot) }
    func get() -> Snapshot { value.withLock { $0 } }
    func set(_ snapshot: Snapshot) { value.withLock { $0 = snapshot } }
}

@MainActor
private final class CountdownRecorder: CountdownPresenting {
    var shownEndsAt: Date?
    var pendingSleepAt: Date?
    var showCount = 0
    var hideCount = 0
    var cancel: (@MainActor @Sendable () -> Void)?
    var shownKind: CountdownKind?
    var shownSound: Bool?

    var isVisible: Bool { shownEndsAt != nil || pendingSleepAt != nil }

    func show(endsAt: Date, kind: CountdownKind, sound: Bool, onCancel: @escaping @MainActor @Sendable () -> Void) {
        shownKind = kind
        shownSound = sound
        show(endsAt: endsAt, onCancel: onCancel)
    }

    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        if shownEndsAt != endsAt { showCount += 1 }
        shownEndsAt = endsAt
        cancel = onCancel
    }

    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        shownEndsAt = nil
        pendingSleepAt = sleepAt
        cancel = onCancel
    }

    func hide() {
        hideCount += 1
        shownEndsAt = nil
        pendingSleepAt = nil
    }
}

/// Counts scans and holds each of the first `held` scans until it is released, to land a request
/// mid-tick and to tell which tick answered it.
private final class ScanGate: Sendable {
    private let scans = Locked(0)
    private let entered: [DispatchSemaphore]
    private let gates: [DispatchSemaphore]
    var count: Int { scans.withLock { $0 } }

    init(held: Int = 1) {
        entered = (0..<held).map { _ in DispatchSemaphore(value: 0) }
        gates = (0..<held).map { _ in DispatchSemaphore(value: 0) }
    }

    func pass() {
        let index = scans.withLock { count in
            count += 1
            return count - 1
        }
        guard index < gates.count else { return }
        entered[index].signal()
        gates[index].wait()
    }

    /// Returns once scan number `scan` (from 1) is being held.
    func waitUntilEntered(_ scan: Int = 1) async {
        let semaphore = entered[scan - 1]
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                semaphore.wait()
                continuation.resume()
            }
        }
    }

    func release(_ scan: Int = 1) { gates[scan - 1].signal() }
}

@MainActor
private struct Harness {
    let home: URL
    let suite: String
    let clock: ManualWallClock
    let snapshots: SnapshotBox
    let log: MemoryEventLog
    let power: DryRunPowerController
    let countdown: CountdownRecorder
    let store: AppStore

    let helpers: FakeHelpers

    init(
        privilege: PrivilegeStatus = .installed, snapshot: Snapshot? = nil, dryRun: Bool = true,
        supportDirectory: URL? = nil, shutdown: (any ShutdownExecuting)? = nil,
        consent: any AutomationConsentRequesting = NoAutomationConsent(),
        scanGate: ScanGate? = nil,
        notifier: any Notifying = RecordingNotifier(authorization: .unavailable),
        activator: any ApplicationActivating = RecordingApplicationActivator(),
        extras: AppExtras = AppExtras(),
        bootTime: Date? = Harness.boot,
        prepare: (LastTrackPaths, UserDefaults) throws -> Void = { _, _ in },
        controller: ((LastTrackPaths, ManualWallClock) -> any PowerControlling)? = nil
    ) throws {
        home = FileManager.default.temporaryDirectory.appending(path: "lt-app-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // An absolute-path suite is stored inside `home`, so cleaning up removes it too.
        suite = home.appending(path: "settings").path
        clock = ManualWallClock(Date(timeIntervalSince1970: 1_800_000_000))
        snapshots = SnapshotBox(snapshot ?? .empty(at: clock.now()))
        log = MemoryEventLog()
        power = DryRunPowerController(log: log, privilege: privilege)
        countdown = CountdownRecorder()
        let snapshots = snapshots
        helpers = FakeHelpers()
        let paths = LastTrackPaths(home: home, dryRun: dryRun, supportDirectory: supportDirectory)
        try prepare(paths, try #require(UserDefaults(suiteName: suite)))
        let dependencies = AppDependencies(
            paths: paths,
            scan: { scanGate?.pass(); return snapshots.get() }, power: controller?(paths, clock) ?? power,
            shutdown: shutdown ?? DryRunShutdownExecutor(power: power, log: log), helpers: helpers, consent: consent,
            log: log, clock: clock,
            dryRun: dryRun, settingsSuite: suite, writesLaunchAgent: false, agentProviders: extras.providers,
            sleeper: extras.sleeper, displayHold: extras.displayHold, screenLocker: extras.screenLocker,
            notifier: notifier, activator: activator, bootTime: { bootTime })
        store = AppStore(dependencies: dependencies, countdown: countdown)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: home)
    }

    /// The boot time the store is told, unless a test gives another.
    static let boot = Date(timeIntervalSince1970: 1_799_990_000)

    func busy(_ count: Int = 1) -> Snapshot {
        let now = clock.now()
        return Snapshot(takenAt: now, sessions: (0..<count).map { index in
            AgentSession(
                id: "s\(index)", pid: Int32(100 + index), name: "session \(index)", status: .busy,
                since: now - 60, cwd: "/tmp/p\(index)")
        })
    }
}

@MainActor
@Test func statusAnswersRunningWithSwitchesAndPower() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy(2))

    let response = await h.store.respond(to: .status)
    let status = try #require(response.status)
    #expect(response.ok)
    #expect(status.app == .running)
    #expect(status.dryRun == true)
    #expect(status.work.agentCount == 2)
    #expect(status.lidAwake?.state == "off")
    #expect(status.shutdown?.state == "disarmed")
    #expect(status.power != nil)
}

@MainActor
@Test func lidAwakeOnHoldsThroughTheDryRunControllerAndOffReleases() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())

    let on = try #require(await h.store.respond(to: .setLidAwake(on: true, scope: nil)).status)
    #expect(on.lidAwake?.state == "holding")
    #expect(on.power?.sleepDisabled == true)
    #expect(h.power.idleAssertionHeld)
    #expect(h.log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1"))
    #expect(h.store.settings.lidAwake)
    #expect(Settings.load(from: try #require(UserDefaults(suiteName: h.suite))).lidAwake)

    let off = try #require(await h.store.respond(to: .setLidAwake(on: false, scope: nil)).status)
    #expect(off.lidAwake?.state == "off")
    #expect(off.power?.sleepDisabled == false)
    // The switch only controls SleepDisabled: the idle assertion follows the work.
    #expect(h.power.idleAssertionHeld)
    #expect(off.idleSleep?.prevented == true)
    #expect(h.log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"))
}

@MainActor
@Test func workAloneKeepsTheMacFromIdleSleepAndSaysSo() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = h.store.start()

    let status = try #require(await h.store.respond(to: .status).status)
    #expect(status.idleSleep == StatusReport.IdleSleep(
        setting: true, state: "holding", prevented: true, detail: IdleAwakeState.preventedLine))
    #expect(status.lidAwake?.state == "off")
    #expect(h.power.idleAssertionHeld)
    #expect(!h.log.lines.contains { $0.contains("disablesleep") })
    #expect(h.store.popover.idleSleepLine == "idle sleep prevented: agents at work")
    #expect(Language.withLanguage(.french) { h.store.popover.idleSleepLine }
        == "veille automatique empêchée\u{00A0}: agents au travail")
    let doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains("Idle sleep prevented: agents at work."))
    let frenchDoctor = try #require(await h.store.respond(to: .doctor, language: .french).doctor)
    #expect(frenchDoctor.notes.contains("Veille automatique empêchée\u{00A0}: agents au travail."))

    h.store.stop()
    #expect(!h.power.idleAssertionHeld, "stop releases the assertion")
}

@MainActor
@Test func theIdleSettingIsPersistedAndTurnsTheAssertionOff() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    await h.store.tickNow()
    #expect(h.power.idleAssertionHeld)

    let off = try #require(await h.store.respond(to: .setKeepAwakeWhileWorking(on: false)).status)
    #expect(off.idleSleep?.setting == false)
    #expect(off.idleSleep?.prevented == false)
    #expect(!h.power.idleAssertionHeld)
    #expect(!Settings.load(from: try #require(UserDefaults(suiteName: h.suite))).keepAwakeWhileWorking)
    #expect(h.store.popover.idleSleepLine == nil)
    #expect(!h.store.popover.keepAwakeWhileWorking)

    h.store.actions.setKeepAwakeWhileWorking(true)
    await h.store.tickNow()
    #expect(h.power.idleAssertionHeld)
}

@MainActor
@Test func aRealInstanceRefusesAnIdleSettingMeantForADryRun() async throws {
    let h = try Harness(dryRun: false)
    defer { h.cleanUp() }
    let response = await h.store.respond(to: ControlRequest.setKeepAwakeWhileWorking(on: false).requiringDryRun())
    #expect(response.error?.code == .refused)
    #expect(h.store.settings.keepAwakeWhileWorking)
}

@MainActor
@Test func aScopeOfAlwaysDoesNotOutliveTheOnThatAskedForIt() async throws {
    let h = try Harness()
    defer { h.cleanUp() }

    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(h.store.policy.lidAwake == .holding)
    #expect(h.store.popover.lidAwakeDetail == "on · always")
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    #expect(h.store.settings.lidAwakeScope == .agents)
    #expect(Settings.load(from: try #require(UserDefaults(suiteName: h.suite))).lidAwakeScope == .agents)

    // The popover's "on", no work, the tail long over: ready, not holding.
    h.clock.advance(by: 120)
    h.store.actions.setLidAwake(true)
    await h.store.tickNow()
    #expect(h.store.policy.lidAwake == .ready)
    #expect(h.store.popover.lidAwakeDetail == "ready, no agents")

    // A socket client sending "on" without a scope after an "off" gets agents too.
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    let on = try #require(await h.store.respond(to: .setLidAwake(on: true, scope: nil)).status)
    #expect(on.lidAwake?.scope == .agents)
    #expect(on.lidAwake?.state == "ready")
}

@MainActor
@Test func thePopoverOnNarrowsAScopeOfAlways() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    h.store.actions.setLidAwake(true)
    await h.store.tickNow()
    #expect(h.store.settings.lidAwakeScope == .agents)
}

@MainActor
@Test func lidAwakeIsRefusedWithoutThePrivilegeRule() async throws {
    let h = try Harness(privilege: .missing)
    defer { h.cleanUp() }

    let response = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(!response.ok)
    #expect(response.error?.code == .permissionMissing)
    #expect(response.error?.code.exitCode == .refused)
    #expect(!h.store.settings.lidAwake)
    #expect(!h.log.lines.contains { $0.contains("disablesleep 1") })

    // The popover switch, unlike the socket, stays on and shows the missing permission.
    h.store.perform(.setLidAwake(on: true, scope: nil))
    await h.store.tickNow()
    #expect(h.store.popover.lidAwake == .needsPermission)
}

@MainActor
@Test func shutdownArmCountsDownAndRunsTheDryRunTiers() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())

    let armed = try #require(await h.store.respond(to: .armShutdown(grace: 10)).status)
    #expect(armed.shutdown?.state == "armed")
    #expect(armed.shutdown?.graceSeconds == 10)

    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 {
        h.clock.advance(by: 2)
        await h.store.tickNow()
    }
    #expect(h.store.popover.countdownSecondsLeft != nil)
    #expect(h.countdown.isVisible)

    for _ in 0..<31 {
        h.clock.advance(by: 2)
        await h.store.tickNow()
    }
    #expect(h.store.policy.shutdown == .disarmed)
    #expect(!h.countdown.isVisible)
    #expect(!h.store.shutdownIssued, "a dry run never counts as a real shutdown")
    // The tiers run in a detached task; give it a moment.
    for _ in 0..<50 where !h.log.lines.contains(where: { $0.hasPrefix("shutdown: tiers done") }) {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(h.log.lines.contains("dry-run: shutdown tier appleEvent: kAEShutDown to loginwindow"))
    #expect(h.log.lines.contains("dry-run: shutdown tier sleepNow (if the event cannot be sent): /usr/bin/pmset sleepnow"))
    #expect(!h.log.lines.contains { $0.contains("/sbin/shutdown") })
}

@MainActor
@Test func slowTicksStillReachTheCountdownButARealSleepRestartsTheGrace() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 30))
    h.snapshots.set(.empty(at: h.clock.now()))
    await h.store.tickNow()
    guard case .armed(_, true, let idleSince?) = h.store.policy.shutdown else {
        Issue.record("grace period not started: \(h.store.policy.shutdown)")
        return
    }

    // Ticks 20 s apart with the Mac awake (slow effects): the grace keeps counting.
    h.clock.advance(by: 20)
    await h.store.tickNow()
    #expect(h.store.policy.shutdown == .armed(grace: 30, workSeen: true, idleSince: idleSince))
    h.clock.advance(by: 20)
    await h.store.tickNow()
    #expect(h.store.popover.countdownSecondsLeft != nil, "the countdown starts once the grace has run")

    // The Mac sleeps 15 s: the countdown restarts in full.
    h.clock.sleep(for: 15)
    await h.store.tickNow()
    #expect(h.store.policy.shutdown == .countdown(grace: 30, endsAt: h.clock.now() + Tunables.countdownDuration))
    #expect(h.log.lines.contains("shutdown: the Mac slept 15 s, countdown restarted"))
}

@MainActor
@Test func cancelFromThePanelDisarms() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 0))
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<2 {
        h.clock.advance(by: 2)
        await h.store.tickNow()
    }
    let cancel = try #require(h.countdown.cancel)
    cancel()
    await h.store.tickNow()
    #expect(h.store.policy.shutdown == .disarmed)
    #expect(!h.countdown.isVisible)
}

@MainActor
@Test func armedIsNeverPersisted() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    _ = await h.store.respond(to: .armShutdown(grace: nil))
    let defaults = try #require(UserDefaults(suiteName: h.suite))
    let keys = defaults.dictionaryRepresentation().keys.filter { $0.lowercased().contains("arm") }
    #expect(keys.isEmpty)
}

@MainActor
@Test func doctorReportsDryRunAndNoOwnership() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    let doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.dryRun)
    #expect(!doctor.ownsSleepDisabled)
    #expect(doctor.appVersion == LastTrackVersion.current)
    #expect(doctor.loginItem == .disabled)
    #expect(doctor.privilegeRule == .unknown, "a dry run never probes sudo")
    #expect(!doctor.notes.isEmpty)
}

@MainActor
@Test func doctorAndLogSayWhenTheScanIsUncertainOrBlind() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(Snapshot(takenAt: h.clock.now(), sessions: [], unrecognizedSessionCount: 2, scanFailed: true))
    await h.store.tickNow()

    let doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains { $0.contains("2 sessions in an unknown state") && $0.contains("file format not recognized") })
    #expect(doctor.notes.contains { $0.contains("Cannot read the sessions") })
    let frenchDoctor = try #require(await h.store.respond(to: .doctor, language: .french).doctor)
    #expect(frenchDoctor.notes.contains { $0.contains("format de fichier non reconnu") && $0.contains("2 sessions") })
    #expect(frenchDoctor.notes.contains { $0.contains("Lecture des sessions impossible") })
    #expect(h.log.lines.contains { $0.contains("scan: sessions unreadable; 2 sessions in an unknown state or format; shutdown held off") })

    h.snapshots.set(.empty(at: h.clock.now()))
    await h.store.tickNow()
    #expect(h.log.lines.contains("scan: clean again"))
}

@MainActor
@Test func stopReleasesWhatIsHeld() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = h.store.start()
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(h.power.idleAssertionHeld)
    h.store.stop()
    #expect(!h.power.idleAssertionHeld)
    #expect(h.power.readings().sleepDisabled == false)
    #expect(h.log.lines.last == "quit: Last Track stopped")
    let late = await h.store.respond(to: .status)
    #expect(!late.ok)
}

@MainActor
@Test func theAppNapOptOutLastsFromStartToStop() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    #expect(!h.store.holdsWatchActivity)
    _ = h.store.start()
    #expect(h.store.holdsWatchActivity)
    h.store.stop()
    #expect(!h.store.holdsWatchActivity)
}

@MainActor
@Test func dryRunLaunchAtLoginOnlyLogs() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.store.setLaunchAtLogin(true)
    #expect(h.store.launchAtLogin)
    #expect(h.store.popover.launchAtLogin)
    #expect(!FileManager.default.fileExists(atPath: LastTrackPaths(home: h.home).launchAgentPlist.path))
    #expect(h.log.lines.contains { $0.hasPrefix("dry-run: write ") && $0.hasSuffix("dev.lasttrack.app.plist") })
}

@Test func launchAgentPlistHasTheSpecKeys() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "lt-la-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: home) }
    let agent = LaunchAgentFile(paths: LastTrackPaths(home: home))
    try agent.install()
    #expect(!agent.isInstalled, "the program it points at does not exist yet")
    let program = home.appending(path: "Applications/Last Track.app/Contents/MacOS/LastTrackApp")
    try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: program)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path(percentEncoded: false))
    #expect(agent.isInstalled)
    let data = try Data(contentsOf: agent.url)
    let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    #expect(plist["Label"] as? String == "dev.lasttrack.app")
    #expect(plist["ProgramArguments"] as? [String] == [home.path(percentEncoded: false) + "Applications/Last Track.app/Contents/MacOS/LastTrackApp"])
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect((plist["KeepAlive"] as? [String: Bool]) == ["SuccessfulExit": false])
    #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
    try agent.remove()
    #expect(!agent.isInstalled)
}

@Test func settingsDomainKeepsDryRunsApart() {
    #expect(AppDependencies.settingsSuite(dryRun: true) == "dev.lasttrack.app.dry-run")
    #expect(AppDependencies.settingsSuite(dryRun: false, mainBundleIdentifier: "dev.lasttrack.app") == nil)
    #expect(AppDependencies.settingsSuite(dryRun: false, mainBundleIdentifier: nil) == "dev.lasttrack.app")
}

@Test func fileLogAppendsTimestampedSingleLines() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "lt-log-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "lasttrack.log")
    let log = FileEventLog(url: url)
    log.log("first")
    log.log("second\nline")
    log.close()
    let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines[0].hasSuffix(" first"))
    #expect(lines[1].hasSuffix(" second line"))
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
}

@Test func fileLogRotatesWhileItRuns() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "lt-log-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "lasttrack.log")
    let rotated = folder.appending(path: "lasttrack.log.1")
    let log = FileEventLog(url: url, maxBytes: 200)
    defer { log.close() }
    for index in 0..<10 { log.log("line \(index) with some padding to fill the file") }

    #expect(FileManager.default.fileExists(atPath: rotated.path))
    let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64)
    #expect(size <= 200)

    log.log("fresh line after the rotation")
    let current = try String(contentsOf: url, encoding: .utf8)
    let old = try String(contentsOf: rotated, encoding: .utf8)
    #expect(current.contains("fresh line after the rotation"))
    #expect(!old.contains("fresh line after the rotation"), "the old descriptor must not follow the renamed file")
    #expect(old.contains("with some padding"))
}

// MARK: Dry run next to the real app

/// A support folder short enough for a socket path (`sun_path` holds 104 bytes).
private func shortSupportFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(
        path: "lt-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@MainActor
@Test func aDryRunAndARealInstanceStartSideBySideOnDifferentSockets() async throws {
    let folder = try shortSupportFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let real = try Harness(dryRun: false, supportDirectory: folder)
    let dry = try Harness(dryRun: true, supportDirectory: folder)
    defer { real.cleanUp(); dry.cleanUp() }

    #expect(real.store.start() == .started)
    #expect(dry.store.start() == .started)
    defer { real.store.stop(); dry.store.stop() }

    let realSocket = real.store.dependencies.paths.controlSocket
    let drySocket = dry.store.dependencies.paths.controlSocket
    #expect(realSocket != drySocket)
    #expect(drySocket.lastPathComponent == "control-dry-run.sock")
    #expect(!real.log.lines.contains { $0.contains("another Last Track") })
    #expect(!dry.log.lines.contains { $0.contains("another Last Track") })
    #expect(FileManager.default.fileExists(atPath: realSocket.path(percentEncoded: false)))
    #expect(FileManager.default.fileExists(atPath: drySocket.path(percentEncoded: false)))

    // Each one answers on its own socket with its own mode. The first status waits for a tick on
    // the main actor, which the rendering tests can hold for seconds: a generous timeout.
    let dryStatus = try await Task.detached {
        try ControlClient(socketPath: drySocket).send(.status, timeout: 20)
    }.value
    let realStatus = try await Task.detached {
        try ControlClient(socketPath: realSocket).send(.status, timeout: 20)
    }.value
    #expect(dryStatus.status?.dryRun == true)
    #expect(realStatus.status?.dryRun == false)
}

@MainActor
@Test func aSecondInstanceOnTheSameFolderExitsAndTheFirstKeepsItsSocket() async throws {
    let folder = try shortSupportFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = try Harness(dryRun: true, supportDirectory: folder)
    let second = try Harness(dryRun: true, supportDirectory: folder)
    defer { first.cleanUp(); second.cleanUp() }

    #expect(first.store.start() == .started)
    defer { first.store.stop() }
    #expect(second.store.start() == .anotherInstanceRunning)
    #expect(FileManager.default.fileExists(atPath: first.store.dependencies.paths.controlSocket.path(percentEncoded: false)))
    #expect(first.store.popover.controlSocketProblem == nil)
}

@MainActor
@Test func aSocketThatCannotOpenIsShownAndTheLockIsStillHeld() async throws {
    let folder = try shortSupportFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = try Harness(dryRun: true, supportDirectory: folder)
    let second = try Harness(dryRun: true, supportDirectory: folder)
    defer { first.cleanUp(); second.cleanUp() }
    // Something that is not a socket sits at the path: never deleted, so the socket cannot open.
    try Data("occupied".utf8).write(to: first.store.dependencies.paths.controlSocket)

    #expect(first.store.start() == .started)
    defer { first.store.stop() }
    #expect(first.store.popover.controlSocketProblem == PopoverState.controlSocketUnavailableLine)
    await first.store.tickNow()
    #expect(first.store.popover.controlSocketProblem == PopoverState.controlSocketUnavailableLine)
    #expect(second.store.start() == .anotherInstanceRunning)
}

@MainActor
@Test func aCommandArrivingMidTickIsAnsweredByThatTick() async throws {
    // The second scan is held too: a reply that waited for a second tick would never come.
    let gate = ScanGate(held: 2)
    let h = try Harness(scanGate: gate)
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())

    h.store.kick()
    await gate.waitUntilEntered(1)
    let reply = Task { await h.store.respond(to: .armShutdown(grace: 30)) }
    for _ in 0..<200 where h.store.pendingCommands.isEmpty {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(h.store.pendingCommands.count == 1)
    gate.release(1)

    let answered = Locked<ControlResponse?>(nil)
    let waiter = Task { @MainActor in
        let response = await reply.value
        answered.withLock { $0 = response }
    }
    for _ in 0..<300 where answered.withLock({ $0 == nil }) {
        try await Task.sleep(for: .milliseconds(10))
    }
    let response = answered.withLock { $0 }
    #expect(response?.status?.shutdown?.state == "armed", "answered after the tick that applied it, not after a second one")
    gate.release(2)
    await waiter.value
}

@MainActor
@Test func aCommandWaitingWhenTheAppStopsIsReleased() async throws {
    let gate = ScanGate()
    let h = try Harness(scanGate: gate)
    defer { h.cleanUp() }
    #expect(h.store.start() == .started)

    await gate.waitUntilEntered()
    let reply = Task { await h.store.respond(to: .disarmShutdown) }
    for _ in 0..<200 where h.store.pendingCommands.isEmpty {
        try await Task.sleep(for: .milliseconds(5))
    }
    h.store.stop()
    gate.release()

    let response = await reply.value
    #expect(response.error?.code == .refused)
}

@MainActor
@Test func aRealInstanceRefusesARequestMeantForADryRun() async throws {
    let h = try Harness(dryRun: false)
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())

    let response = await h.store.respond(to: ControlRequest.armShutdown(grace: 30).requiringDryRun())
    #expect(!response.ok)
    #expect(response.error?.code == .refused)
    #expect(h.store.pendingCommands.isEmpty)
    #expect(h.store.policy == .initial)

    await h.store.tickNow()
    #expect(h.store.policy.shutdown == .disarmed)

    let lid = await h.store.respond(to: ControlRequest.setLidAwake(on: true, scope: .always).requiringDryRun())
    #expect(lid.error?.code == .refused)
    #expect(!h.store.settings.lidAwake)
}

@MainActor
@Test func aDryRunInstanceAcceptsARequestMeantForADryRun() async throws {
    let h = try Harness(dryRun: true)
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    let response = await h.store.respond(to: ControlRequest.armShutdown(grace: 30).requiringDryRun())
    #expect(response.ok)
    #expect(response.status?.shutdown?.state == "armed")
}

@Test func overriddenSupportFolderGivesTheDryRunItsOwnSettingsStore() {
    let folder = URL(filePath: "/private/tmp/lt-support", directoryHint: .isDirectory)
    let paths = LastTrackPaths(home: URL(filePath: "/Users/me", directoryHint: .isDirectory), dryRun: true, supportDirectory: folder)
    #expect(AppDependencies.settingsSuite(dryRun: true, paths: paths) == "/private/tmp/lt-support/settings")
    #expect(AppDependencies.settingsSuite(dryRun: true, paths: LastTrackPaths(home: paths.home, dryRun: true)) == "dev.lasttrack.app.dry-run")
}

// MARK: Hung commands

/// Every command hangs until its deadline (scaled down to 0.2 s) and times out.
private final class HangingRunner: CommandRunning {
    func run(_ command: ExternalCommand) -> CommandResult {
        Thread.sleep(forTimeInterval: min(command.timeout ?? 0.2, 0.2))
        return .timeout
    }
    func spawnDetached(_ command: ExternalCommand) throws -> Int32 { throw CommandRunnerError.spawnFailed(command: command.commandLine, errno: EPERM) }
    func isDetachedRunning(pid: Int32) -> Bool { false }
    func terminateDetached(pid: Int32) {}
}

private struct QuietProbe: PowerProbing {
    func sleepDisabled() -> Bool? { false }
    func lidClosed() -> Bool? { false }
    func battery() -> BatteryReading? { nil }
    func thermal() -> ThermalLevel { .nominal }
}

private struct NoAssertions: IdleAssertionCreating {
    func create(name: String) -> Result<UInt32, IdleAssertionError> { .success(1) }
    func release(_ id: UInt32) {}
}

@MainActor
@Test func aHungSudoNeitherFreezesATickNorTheQuit() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "lt-hung-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let log = MemoryEventLog()
    let paths = LastTrackPaths(home: home)
    let power = SystemPowerController(
        paths: paths, log: log,
        environment: SystemPowerEnvironment(
            runner: HangingRunner(), probe: QuietProbe(), assertions: NoAssertions(), appPID: getpid(), userName: "alice",
            homeFolder: "/Users/alice"))
    let dependencies = AppDependencies(
        paths: paths, scan: { .empty(at: Date()) }, power: power,
        shutdown: DryRunShutdownExecutor(power: DryRunPowerController(log: log), log: log), log: log,
        clock: SystemWallClock(), dryRun: false, settingsSuite: home.appending(path: "settings").path, writesLaunchAgent: false)
    let store = AppStore(dependencies: dependencies, countdown: CountdownRecorder())

    // The bound is three real probe deadlines, not the 0.2 s each fake command takes: the main
    // actor is shared with the rendering tests, which have held it for more than six seconds
    // while this test waits to resume. A tick that waited on its commands one after another, or
    // retried them, would still take far longer.
    let bound = Duration.seconds(3 * PowerCommands.probeTimeout)
    let started = ContinuousClock.now
    await store.tickNow()
    #expect(ContinuousClock.now - started < bound)
    #expect(store.privilege == .unknown, "a hung probe never reads as a missing rule")

    _ = store.start()
    let stopping = ContinuousClock.now
    store.stop()
    #expect(ContinuousClock.now - stopping < bound)
}

// MARK: Fired shutdown and its follow-up

/// Tiers that always hand the follow-up to helper pid 7777, and count their runs.
private final class DelegatingExecutor: ShutdownExecuting {
    private let runs = Locked(0)
    var runCount: Int { runs.withLock { $0 } }
    func appleEventPermission() -> AppleEventPermission { .granted }
    func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult] {
        runs.withLock { $0 += 1 }
        return [
            ShutdownTierResult(tier: .resetSleepDisabled, outcome: .performed),
            ShutdownTierResult(tier: .appleEvent, outcome: .performed),
            ShutdownTierResult(tier: .fallbackHelper, outcome: .delegated(pid: 7777)),
        ]
    }
}

final class FakeHelpers: HelperProcessControlling {
    private let state = Locked<(running: Set<Int32>, terminated: [Int32])>(([], []))
    var terminated: [Int32] { state.withLock { $0.terminated } }
    func setRunning(_ pids: Set<Int32>) { state.withLock { $0.running = pids } }
    func startTime(pid: Int32) -> Double? { 1_799_999_000 }
    func isRunning(_ helper: HelperProcess, named name: String) -> Bool {
        name == "lasttrack-shutdown-fallback" && state.withLock { $0.running.contains(helper.pid) }
    }
    func terminate(_ helper: HelperProcess, named name: String) -> Bool {
        guard isRunning(helper, named: name) else { return false }
        state.withLock {
            $0.running.remove(helper.pid)
            $0.terminated.append(helper.pid)
        }
        return true
    }
}

@MainActor
private func fired(_ h: Harness) async throws {
    h.helpers.setRunning([7777])
    await h.store.execute(.shutdown)
    for _ in 0..<100 where h.store.pendingShutdown?.helper == nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(h.store.pendingShutdown?.helper?.pid == 7777)
    #expect(h.store.shutdownIssued)
}

@MainActor
@Test func aFiredShutdownIsPendingWithItsHelperAndShowsTheCancel() async throws {
    let executor = DelegatingExecutor()
    let h = try Harness(dryRun: false, shutdown: executor)
    defer { h.cleanUp() }
    try await fired(h)

    let marker = try #require(ShutdownPending.read(from: h.store.dependencies.paths.shutdownPendingMarker))
    #expect(marker.helper == HelperProcess(pid: 7777, startTime: 1_799_999_000))
    #expect(marker.firedAt == h.clock.now())
    #expect(h.countdown.pendingSleepAt == h.clock.now() + 90)
    #expect(h.store.popover.pendingShutdownDetail == "sleeping in 90 s if the Mac is still on")
    #expect(Language.withLanguage(.french) { h.store.popover.pendingShutdownDetail }
        == "veille dans 90 s si le Mac est encore allumé")
    let status = h.store.statusReport()
    #expect(status.shutdown?.pendingFallback == .init(pid: 7777, firedAt: h.clock.now()))
    #expect(status.shutdown?.detail == "sleeping in 90 s if the Mac is still on")
    #expect(h.store.statusReport(language: .french).shutdown?.detail == "veille dans 90 s si le Mac est encore allumé")
    // A French reply leaves the app's own language alone.
    #expect(h.store.statusReport().shutdown?.detail == "sleeping in 90 s if the Mac is still on")
}

@MainActor
@Test func aSecondShutdownWhileTheHelperIsAliveIsIgnored() async throws {
    let executor = DelegatingExecutor()
    let h = try Harness(dryRun: false, shutdown: executor)
    defer { h.cleanUp() }
    try await fired(h)

    await h.store.execute(.shutdown)
    try await Task.sleep(for: .milliseconds(50))

    #expect(executor.runCount == 1)
    #expect(h.log.lines.contains { $0.hasPrefix("shutdown: already pending") })
}

@MainActor
@Test(arguments: [UserCommand.disarmShutdown, .cancelCountdown, .armShutdown(grace: nil)])
func aCommandAfterTheFireCancelsTheFollowUp(_ command: UserCommand) async throws {
    let h = try Harness(dryRun: false, shutdown: DelegatingExecutor())
    defer { h.cleanUp() }
    try await fired(h)

    h.store.perform(command)
    await h.store.tickNow()

    #expect(h.helpers.terminated == [7777])
    #expect(!h.store.shutdownIssued)
    #expect(h.store.pendingShutdown == nil)
    #expect(!FileManager.default.fileExists(atPath: h.store.dependencies.paths.shutdownPendingMarker.path(percentEncoded: false)))
    #expect(!h.countdown.isVisible)
}

@MainActor
@Test func aControlRequestAfterTheFireCancelsTheFollowUp() async throws {
    let h = try Harness(dryRun: false, shutdown: DelegatingExecutor())
    defer { h.cleanUp() }
    try await fired(h)

    let response = await h.store.respond(to: .cancelCountdown)

    #expect(response.ok)
    #expect(response.status?.shutdown?.pendingFallback == nil)
    #expect(h.helpers.terminated == [7777])
    #expect(!h.store.shutdownIssued)
}

@MainActor
@Test func workComingBackWhileTheFollowUpIsPendingCancelsIt() async throws {
    let h = try Harness(dryRun: false, shutdown: DelegatingExecutor())
    defer { h.cleanUp() }
    try await fired(h)

    h.snapshots.set(h.busy())
    await h.store.tickNow()

    #expect(h.helpers.terminated == [7777])
    #expect(!h.store.shutdownIssued)
}

/// Holds tier 1 until released, then reports whether it saw the cancel and, like tiers whose
/// event was already sent, hands the follow-up to helper 7777 anyway.
private final class GatedExecutor: ShutdownExecuting {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let sawCancel = Locked<Bool?>(nil)
    var sawCancelled: Bool? { sawCancel.withLock { $0 } }
    func appleEventPermission() -> AppleEventPermission { .granted }
    func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult] {
        entered.signal()
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                self.release.wait()
                continuation.resume()
            }
        }
        sawCancel.withLock { $0 = cancellation.isCancelled }
        return [
            ShutdownTierResult(tier: .resetSleepDisabled, outcome: .performed),
            ShutdownTierResult(tier: .appleEvent, outcome: .performed),
            ShutdownTierResult(tier: .fallbackHelper, outcome: .delegated(pid: 7777)),
        ]
    }
}

@MainActor
@Test func aCancelDuringTheTiersReachesTheExecutorAndKillsALateHelper() async throws {
    let executor = GatedExecutor()
    let h = try Harness(dryRun: false, shutdown: executor)
    defer { h.cleanUp() }
    h.helpers.setRunning([7777])
    await h.store.execute(.shutdown)
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            executor.entered.wait()
            continuation.resume()
        }
    }

    h.store.perform(.cancelCountdown)
    executor.release.signal()
    for _ in 0..<200 where h.helpers.terminated.isEmpty {
        try await Task.sleep(for: .milliseconds(10))
    }

    #expect(executor.sawCancelled == true, "the executor reads the cancel before it spawns or sends")
    #expect(h.helpers.terminated == [7777], "a helper reported after the cancel is terminated")
    #expect(h.store.pendingShutdown == nil)
    #expect(!h.store.shutdownIssued)
    #expect(!FileManager.default.fileExists(atPath: h.store.dependencies.paths.shutdownPendingMarker.path(percentEncoded: false)))
}

@MainActor
@Test func quittingLeavesTheHelperAlone() async throws {
    let h = try Harness(dryRun: false, shutdown: DelegatingExecutor())
    defer { h.cleanUp() }
    _ = h.store.start()
    try await fired(h)

    h.store.stop()

    #expect(h.helpers.terminated.isEmpty)
    #expect(FileManager.default.fileExists(atPath: h.store.dependencies.paths.shutdownPendingMarker.path(percentEncoded: false)))
}

@MainActor
@Test func aWakeEndsThePendingState() async throws {
    let h = try Harness(dryRun: false, shutdown: DelegatingExecutor())
    defer { h.cleanUp() }
    try await fired(h)
    h.store.systemDidWake()
    #expect(h.store.pendingShutdown == nil)
    #expect(!h.store.shutdownIssued)
}

@MainActor
@Test(arguments: [true, false])
func aFreshMarkerAtLaunchHoldsNothingOnTheFirstTick(_ withMarker: Bool) async throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let h = try Harness(dryRun: false) { paths, defaults in
        var settings = Settings.defaults
        settings.lidAwake = true
        settings.lidAwakeScope = .always
        settings.save(to: defaults)
        if withMarker {
            try ShutdownPending(firedAt: start - 30, helper: HelperProcess(pid: 7777, startTime: 1)).write(to: paths.shutdownPendingMarker)
        }
    }
    defer { h.cleanUp() }

    await h.store.tickNow()

    let held = h.log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1")
    #expect(held == !withMarker)
    #expect(h.store.shutdownIssued == withMarker)
    if withMarker {
        #expect(h.store.pendingShutdown?.helper?.pid == 7777, "adopted so the cancel still works")
        h.helpers.setRunning([7777])
        h.store.perform(.cancelCountdown)
        #expect(h.helpers.terminated == [7777])
        #expect(!h.store.shutdownIssued)
    }
}

@MainActor
@Test func aStaleMarkerAtLaunchIsDropped() async throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let h = try Harness(dryRun: false) { paths, _ in
        try ShutdownPending(firedAt: start - 600).write(to: paths.shutdownPendingMarker)
    }
    defer { h.cleanUp() }
    #expect(!h.store.shutdownIssued)
    #expect(h.store.pendingShutdown == nil)
    #expect(!FileManager.default.fileExists(atPath: h.store.dependencies.paths.shutdownPendingMarker.path(percentEncoded: false)))
}

@MainActor
@Test func aDryRunFireLeavesNothingPending() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    await h.store.execute(.shutdown)
    for _ in 0..<100 where h.store.pendingShutdown != nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(h.store.pendingShutdown == nil)
    #expect(!h.store.shutdownIssued)
    #expect(h.helpers.terminated.isEmpty)
}

// MARK: Automation consent at arm time

/// Executor whose permission probe answers what the test sets; it never runs tiers.
private final class PermissionExecutor: ShutdownExecuting {
    private let current: Locked<AppleEventPermission>
    init(_ permission: AppleEventPermission) { current = Locked(permission) }
    func set(_ permission: AppleEventPermission) { current.withLock { $0 = permission } }
    func appleEventPermission() -> AppleEventPermission { current.withLock { $0 } }
    func execute(cancellation: ShutdownCancellation) async -> [ShutdownTierResult] { [] }
}

/// Stands for the consent dialog: blocks until released, counts its calls.
private final class BlockingConsent: AutomationConsentRequesting {
    private let calls = Locked(0)
    let release = DispatchSemaphore(value: 0)
    let answer: AppleEventPermission
    init(answer: AppleEventPermission = .granted) { self.answer = answer }
    var callCount: Int { calls.withLock { $0 } }
    func requestConsent() -> AppleEventPermission {
        calls.withLock { $0 += 1 }
        release.wait()
        return answer
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor
@Test func armingWithAConsentStillToGiveAsksOnceAndRepliesWithoutWaitingForTheDialog() async throws {
    let executor = PermissionExecutor(.wouldPrompt)
    let consent = BlockingConsent(answer: .granted)
    let h = try Harness(dryRun: false, shutdown: executor, consent: consent)
    defer {
        consent.release.signal()
        h.cleanUp()
    }

    let response = await h.store.respond(to: .armShutdown(grace: nil))
    // The reply is here while the fake dialog is still blocked.
    #expect(response.ok)
    #expect(response.automationConsent == .requested)
    #expect(response.warning == AutomationConsent.requestedWarning)
    await waitUntil { consent.callCount == 1 }
    #expect(consent.callCount == 1)
    #expect(h.store.consentRequestInFlight)
    #expect(h.store.popover.automationConsentLine == AutomationConsent.requestedWarning)

    // A second arm while the dialog is open does not open another one.
    let again = await h.store.respond(to: .armShutdown(grace: nil))
    #expect(again.automationConsent == .requested)

    executor.set(.granted)
    consent.release.signal()
    await waitUntil { !h.store.consentRequestInFlight }
    #expect(consent.callCount == 1)
    #expect(h.store.automationPermission == .granted)
    #expect(h.store.popover.automationConsentLine == nil)
}

@MainActor
@Test func aDryRunNeverAsksForTheConsent() async throws {
    let consent = BlockingConsent()
    let h = try Harness(dryRun: true, shutdown: PermissionExecutor(.wouldPrompt), consent: consent)
    defer {
        consent.release.signal()
        h.cleanUp()
    }
    let response = await h.store.respond(to: .armShutdown(grace: nil))
    h.store.perform(.armShutdown(grace: nil))
    await h.store.tickNow()
    try? await Task.sleep(for: .milliseconds(50))
    #expect(consent.callCount == 0)
    #expect(response.automationConsent == .unknown)
    #expect(response.warning == nil)
    #expect(h.store.popover.automationConsentLine == nil)
}

@MainActor
@Test(arguments: [AppleEventPermission.granted, .denied])
func aConsentAlreadyDecidedIsNeverAskedAgain(_ permission: AppleEventPermission) async throws {
    let consent = BlockingConsent()
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(permission), consent: consent)
    defer {
        consent.release.signal()
        h.cleanUp()
    }
    let response = await h.store.respond(to: .armShutdown(grace: nil))
    #expect(consent.callCount == 0)
    if permission == .granted {
        #expect(response.automationConsent == .granted)
        #expect(response.warning == nil)
        #expect(h.store.popover.automationConsentLine == nil)
    } else {
        #expect(response.automationConsent == .denied)
        #expect(response.warning == AutomationConsent.deniedWarning)
        #expect(h.store.popover.automationConsentLine == AutomationConsent.deniedWarning)
    }
}

@MainActor
@Test func thePopoverArmAlsoAsksAndTheLineGoesWhenDisarmed() async throws {
    let consent = BlockingConsent()
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(.wouldPrompt), consent: consent)
    defer {
        consent.release.signal()
        h.cleanUp()
    }
    h.store.perform(.armShutdown(grace: nil))
    await waitUntil { consent.callCount == 1 }
    await h.store.tickNow()
    #expect(consent.callCount == 1)
    #expect(h.store.popover.automationConsentLine == AutomationConsent.requestedWarning)
    h.store.perform(.disarmShutdown)
    await h.store.tickNow()
    #expect(h.store.popover.automationConsentLine == nil)
}

@MainActor
@Test func doctorSaysWhatHappensWithoutTheConsent() async throws {
    let executor = PermissionExecutor(.denied)
    let h = try Harness(dryRun: false, shutdown: executor)
    defer { h.cleanUp() }
    var doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains(AutomationConsent.deniedNote))
    executor.set(.wouldPrompt)
    doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains(AutomationConsent.notYetAskedNote))
}

// MARK: - SleepDisabled writes that fail or do not take

/// A controller that writes nothing: SleepDisabled is a variable, ownership flags are real files
/// under the harness home, and failures are scripted.
private final class ScriptedPower: PowerControlling, @unchecked Sendable {
    private let lock = NSLock()
    private let paths: LastTrackPaths
    private let clock: ManualWallClock
    private var sleepDisabled = false
    private var privilege: PrivilegeStatus
    var onBattery = false
    var batteryPercent = 100
    /// A release reads back 1. `keepFlag`: the flag stays (still ours) or goes (not ours any more).
    var releaseSticks = false
    var keepFlagOnStuckRelease = true
    var acquireFails = false
    var releaseNeedsPermission = false
    /// Thrown by `installPrivilegeRule` instead of installing.
    var installError: (any Error)?
    private(set) var acquires: [Date] = []
    private(set) var releases: [Date] = []
    private(set) var ruleRemovals = 0
    private(set) var ruleInstalls = 0
    /// The rule of an earlier version, which also granted a shutdown, is in place.
    var olderRule = false
    private(set) var olderRuleProbes = 0

    init(paths: LastTrackPaths, clock: ManualWallClock, privilege: PrivilegeStatus = .installed) {
        self.paths = paths
        self.clock = clock
        self.privilege = privilege
    }

    func with<T>(_ body: (ScriptedPower) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(self)
    }

    func setPrivilege(_ value: PrivilegeStatus) { with { $0.privilege = value } }

    func readings() -> PowerReadings {
        with {
            PowerReadings(
                onBattery: $0.onBattery, batteryPercent: $0.batteryPercent, thermal: .nominal, lidClosed: false,
                sleepDisabled: $0.sleepDisabled)
        }
    }

    func privilegeStatus() -> PrivilegeStatus { with { $0.privilege } }

    func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite {
        try with { power in
            if disabled {
                power.acquires.append(power.clock.now())
                if power.acquireFails {
                    throw PowerControlError.commandFailed(command: "/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1", status: 1)
                }
                try FileManager.default.createDirectory(at: power.paths.applicationSupport, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: power.paths.ownershipFlag(id: "x").path(percentEncoded: false), contents: Data())
                power.sleepDisabled = true
                return SleepDisabledWrite(requested: true, actual: true, dryRun: false)
            }
            power.releases.append(power.clock.now())
            if power.releaseNeedsPermission { throw PowerControlError.permissionMissing }
            if power.releaseSticks {
                if !power.keepFlagOnStuckRelease { power.removeFlags() }
                return SleepDisabledWrite(requested: false, actual: true, dryRun: false)
            }
            power.sleepDisabled = false
            power.removeFlags()
            return SleepDisabledWrite(requested: false, actual: false, dryRun: false)
        }
    }

    private func removeFlags() {
        for flag in paths.existingOwnershipFlags() { try? FileManager.default.removeItem(at: flag) }
    }

    /// What the watchdog does when the heartbeat goes stale: SleepDisabled back to 0, flag removed.
    func releaseAsTheWatchdog() {
        with { power in
            power.sleepDisabled = false
            power.removeFlags()
        }
    }

    func setIdleAssertion(_ held: Bool) throws {}
    func reconcileAtLaunch(wantSleepDisabled: Bool) throws {}
    func releaseForQuit() throws {}
    func olderRuleGrantsShutdown() -> Bool {
        with { power in
            power.olderRuleProbes += 1
            return power.olderRule
        }
    }
    func installPrivilegeRule() throws {
        try with { power in
            power.ruleInstalls += 1
            if let error = power.installError { throw error }
            power.privilege = .installed
            power.olderRule = false
        }
    }
    func removePrivilegeRule() throws {
        with { power in
            power.ruleRemovals += 1
            power.sleepDisabled = false
            power.removeFlags()
            power.privilege = .missing
        }
    }
}

@MainActor
private func scriptedHarness(
    privilege: PrivilegeStatus = .installed, notifier: any Notifying = RecordingNotifier(authorization: .unavailable),
    extras: AppExtras = AppExtras(), scanGate: ScanGate? = nil
) throws -> (Harness, ScriptedPower) {
    let box = Box<ScriptedPower>()
    let h = try Harness(dryRun: false, scanGate: scanGate, notifier: notifier, extras: extras, controller: { paths, clock in
        let power = ScriptedPower(paths: paths, clock: clock, privilege: privilege)
        box.value = power
        return power
    })
    return (h, try #require(box.value))
}

private final class Box<T>: @unchecked Sendable { var value: T? }

@MainActor
private func tick(_ h: Harness, seconds: TimeInterval = Tunables.tickInterval) async {
    h.clock.advance(by: seconds)
    await h.store.tickNow()
}

@MainActor
@Test func aReleaseThatDoesNotTakeWhileOursIsTriedAgainOnTheNextTick() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: nil))
    #expect(power.acquires.count == 1)

    power.releaseSticks = true
    let off = try #require(await h.store.respond(to: .setLidAwake(on: false, scope: nil)).status)
    #expect(power.releases.count == 1)
    #expect(off.power?.sleepDisabled == true)
    #expect(off.lidAwake?.problem != nil, "the status says the release did not take")

    await tick(h)
    #expect(power.releases.count == 2, "released again")

    power.releaseSticks = false
    await tick(h, seconds: 4)
    #expect(power.releases.count == 3)
    #expect(h.store.statusReport().lidAwake?.problem == nil)
    for _ in 0..<10 { await tick(h) }
    #expect(power.releases.count == 3, "done once it took")
}

@MainActor
@Test func aReleaseThatDoesNotTakeWithoutOurFlagIsLeftAlone() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: nil))
    power.releaseSticks = true
    power.keepFlagOnStuckRelease = false
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    for _ in 0..<40 { await tick(h) }
    #expect(power.releases.count == 1, "a 1 that is not ours is never fought")
}

@MainActor
@Test func aFailingAcquireBacksOffInsteadOfRetryingEveryTick() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    power.acquireFails = true
    h.snapshots.set(h.busy())
    let start = h.clock.now()
    let status = try #require(await h.store.respond(to: .setLidAwake(on: true, scope: nil)).status)
    #expect(status.lidAwake?.problem?.contains("pmset") == true)
    for _ in 0..<150 { await tick(h, seconds: 1) }
    let offsets = power.acquires.map { Int($0.timeIntervalSince(start).rounded()) }
    let gaps = zip(offsets.dropFirst(), offsets).map { $0 - $1 }
    #expect(gaps == [2, 4, 8, 16, 32, 60], "attempts at \(offsets)")
    #expect(h.log.lines.filter { $0.contains("SleepDisabled 1 failed") }.count == 1, "logged once")

    // A settings change tries again at once.
    let before = power.acquires.count
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    await tick(h, seconds: 1)
    #expect(power.acquires.count == before + 1)

    // Success clears the backoff and the problem.
    power.acquireFails = false
    for _ in 0..<70 { await tick(h, seconds: 1) }
    #expect(h.store.statusReport().lidAwake?.problem == nil)
    #expect(h.store.policy.sleepDisabledRequested)
}

// MARK: - SleepDisabled stuck at 1 once the rule is gone

@MainActor
@Test func aReleaseRefusedBySudoIsTriedOncePerRefreshAndTheMacIsShownStuckAwake() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: nil))
    #expect(h.store.policy.lidAwake == .holding)

    // The rule disappears while holding.
    power.setPrivilege(.missing)
    power.releaseNeedsPermission = true
    let start = h.clock.now()
    for _ in 0..<120 { await tick(h) }  // 240 s
    let offsets = power.releases.map { Int($0.timeIntervalSince(start)) }
    #expect(offsets.count == 4, "one release attempt per refresh interval, got \(offsets)")
    #expect(zip(offsets.dropFirst(), offsets).allSatisfy { $0 - $1 == Int(AppStore.privilegeRefreshInterval) })
    #expect(power.ruleRemovals == 0 && power.ruleInstalls == 0, "no tick ever opens a prompt")

    // Stuck awake, whatever the switch says.
    #expect(h.store.popover.sleepDisabledStuck)
    #expect(h.store.popover.lidAwakeDetail == "The Mac can’t sleep (SleepDisabled=1)")
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    #expect(h.store.popover.lidAwakeDetail == StuckAwake.line)
    #expect(h.store.statusReport().lidAwake?.problem == StuckAwake.line)
    let doctor = try #require(await h.store.respond(to: .doctor).doctor)
    #expect(doctor.notes.contains(StuckAwake.doctorNote))

    // The owner presses "Restore sleep": one prompt, and the Mac can sleep again.
    await h.store.resetSleepDisabled()
    #expect(power.ruleRemovals == 1)
    #expect(!h.store.popover.sleepDisabledStuck)
    #expect(h.store.statusReport().lidAwake?.problem == nil)
    for _ in 0..<40 { await tick(h) }
    #expect(power.ruleRemovals == 1)
}

@MainActor
@Test func aRefusedReleaseIsTriedAgainAtOnceWhenTheRuleIsBack() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: nil))
    power.setPrivilege(.missing)
    power.releaseNeedsPermission = true
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    #expect(power.releases.count == 1)
    #expect(h.store.popover.sleepDisabledStuck)

    // Reinstalled from the second choice: the refresh after the prompt says installed.
    power.releaseNeedsPermission = false
    h.store.actions.requestPermission()
    for _ in 0..<20 where power.releases.count < 2 { await tick(h) }
    #expect(power.ruleInstalls == 1)
    #expect(power.releases.count == 2)
    #expect(!h.store.popover.sleepDisabledStuck)
}

@MainActor
@Test func aFailedInstallIsShownUntilTheNextAttemptAndACancelShowsNothing() async throws {
    let (h, power) = try scriptedHarness(privilege: .missing)
    defer { h.cleanUp() }
    func install(_ error: (any Error)?) async {
        power.with { $0.installError = error }
        let before = power.with { $0.ruleInstalls }
        h.store.actions.requestPermission()
        for _ in 0..<50 where power.with({ $0.ruleInstalls }) == before || h.store.installingPrivilege {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await tick(h)
    }

    await install(PowerControlError.invalidUserName("john smith"))
    #expect(h.store.popover.privilegeInstallProblem == .invalidUserName("john smith"))
    #expect(h.store.popover.privilegeInstallLine == PrivilegeInstallProblem.invalidUserName("john smith").line)
    // The complete rule is in the doctor while the problem stands, in the language asked for.
    let detail = Language.english.strings.privilegeInstallDetail(.invalidUserName("john smith"))
    #expect(detail.contains("255"))
    #expect(await h.store.doctorReport().notes.contains(detail))
    let frenchDetail = Language.french.strings.privilegeInstallDetail(.invalidUserName("john smith"))
    #expect(await h.store.doctorReport(language: .french).notes.contains(frenchDetail))

    await install(PowerControlError.userCancelled)
    #expect(h.store.popover.privilegeInstallProblem == nil, "the next attempt clears it, and a cancel is no failure")
    #expect(!(await h.store.doctorReport().notes.contains(detail)), "no problem, no note")

    await install(PowerControlError.ruleNotActive)
    #expect(h.store.popover.privilegeInstallProblem == .ruleNotActive)

    await install(PowerControlError.commandFailed(command: "/usr/bin/osascript (administrator prompt)", status: 1))
    #expect(h.store.popover.privilegeInstallProblem == .promptFailed(status: 1))

    await install(nil)
    #expect(h.store.popover.privilegeInstallProblem == nil, "a success clears it")
    #expect(h.store.popover.lidAwake != .needsPermission)
}

/// A shutdown that cannot be sent puts the Mac to sleep: the notification says what will happen,
/// as the switch and the countdown do.
@MainActor
@Test(arguments: Language.allCases, [
    (AppleEventPermission.granted, false), (.denied, true), (.wouldPrompt, true), (.unknown, true),
])
func theNotificationOfAHeldOffEndActionIsWordedLikeTheSwitch(
    language: Language, permission: (AppleEventPermission, Bool)
) async throws {
    let notifier = TextNotifier()
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(permission.0), notifier: notifier)
    defer { h.cleanUp() }
    await h.store.execute(.saveSettings(Settings(endAction: .shutdown, notificationsEnabled: true)))
    _ = await h.store.respond(to: .doctor)

    await Language.withLanguage(language) {
        await h.store.execute(.notify(.endActionCancelled(action: .shutdown, reason: .scanFailed)))
    }
    let worded: EndAction = permission.1 ? .sleep : .shutdown
    let expected = Language.withLanguage(language) {
        NotificationEvent.endActionCancelled(action: worded, reason: .scanFailed).text(hideSessionNames: false)
    }
    #expect(notifier.texts == [expected])
    let held = language == .french
        ? (worded == .sleep ? "Mise en veille retenue" : "Extinction retenue")
        : (worded == .sleep ? "Sleep held off" : "Shutdown held off")
    #expect(notifier.texts.first?.title == held)
}

@MainActor
@Test func aDryRunKeepsTheShutdownWordingOfTheNotification() async throws {
    let notifier = TextNotifier()
    let h = try Harness(dryRun: true, notifier: notifier)
    defer { h.cleanUp() }
    await h.store.execute(.saveSettings(Settings(endAction: .shutdown, notificationsEnabled: true)))
    await h.store.execute(.notify(.endActionCancelled(action: .shutdown, reason: .uncertainSession)))
    #expect(notifier.texts.first?.title == Language.english.strings.notificationTitle(.endActionCancelled(action: .shutdown, reason: .scanFailed)))
}

@MainActor
@Test func theRuleOfAnEarlierVersionAsksForTheReinstallUntilItIsDone() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    power.with { $0.olderRule = true }

    await h.store.tickNow()
    #expect(h.store.olderRuleGrantsShutdown)
    #expect(h.store.popover.olderRuleLine != nil)
    let doctor = await h.store.doctorReport()
    #expect(doctor.notes.contains(Language.english.strings.olderRuleNote))
    let french = await h.store.doctorReport(language: .french)
    #expect(french.notes.contains(Language.french.strings.olderRuleNote))

    // Only a prompt changes the rule: the ticks do not ask sudo about it again.
    let probes = power.with { $0.olderRuleProbes }
    for _ in 0..<40 { await tick(h) }
    #expect(power.with { $0.olderRuleProbes } == probes)

    h.store.actions.requestPermission()
    for _ in 0..<50 where power.with({ $0.ruleInstalls }) == 0 || h.store.installingPrivilege {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(power.with { $0.ruleInstalls } == 1)
    #expect(!h.store.olderRuleGrantsShutdown)
    #expect(h.store.popover.olderRuleLine == nil)
    let after = await h.store.doctorReport()
    #expect(!after.notes.contains(Language.english.strings.olderRuleNote))
}

@Test func everyInstallFailureButACancelIsAProblem() {
    #expect(PrivilegeInstallProblem(PowerControlError.userCancelled) == nil)
    #expect(PrivilegeInstallProblem(PowerControlError.invalidUserName("x y")) == .invalidUserName("x y"))
    #expect(PrivilegeInstallProblem(PowerControlError.invalidHomeFolder("/a'b")) == .invalidHomeFolder)
    #expect(PrivilegeInstallProblem(PowerControlError.ruleNotActive) == .ruleNotActive)
    #expect(PrivilegeInstallProblem(PowerControlError.commandFailed(command: "x", status: 3)) == .promptFailed(status: 3))
    #expect(PrivilegeInstallProblem(CocoaError(.fileNoSuchFile)) == .unexpected)
}

@Test func stuckAwakeNeedsOurFlagAOneAndARuleThatDoesNotAnswer() {
    #expect(StuckAwake.isStuck(privilege: .missing, ownsSleepDisabled: true, sleepDisabled: true))
    #expect(StuckAwake.isStuck(privilege: .unknown, ownsSleepDisabled: true, sleepDisabled: true))
    #expect(!StuckAwake.isStuck(privilege: .installed, ownsSleepDisabled: true, sleepDisabled: true))
    #expect(!StuckAwake.isStuck(privilege: .missing, ownsSleepDisabled: false, sleepDisabled: true))
    #expect(!StuckAwake.isStuck(privilege: .missing, ownsSleepDisabled: true, sleepDisabled: false))
}

// MARK: A scan that does not answer

@MainActor
@Test(.timeLimit(.minutes(1)))
func aScanThatNeverAnswersStepsThePolicyBlindSoTheGuardsStillRun() async throws {
    let gate = ScanGate()
    let (h, power) = try scriptedHarness(scanGate: gate)
    defer {
        gate.release()
        h.cleanUp()
    }
    h.store.scanDeadline = 0.05

    let on = try #require(await h.store.respond(to: .setLidAwake(on: true, scope: .always)).status)
    #expect(on.lidAwake?.state == "holding")
    #expect(h.store.snapshot.scanFailed, "the tick went on with a blind scan")
    #expect(h.log.lines.contains { $0.hasPrefix("scan: no answer within") })

    // The battery runs low while the scan is still stuck: the guard releases the hold.
    power.with { $0.onBattery = true; $0.batteryPercent = 3 }
    await tick(h)
    #expect(h.store.policy.lidAwake == .releasedBattery(percent: 3))
    #expect(power.releases.count == 1)
    #expect(h.store.snapshot.scanFailed)
    #expect(gate.count == 1, "no second scan while the first one is stuck")
    #expect(h.store.policy.shutdown == .disarmed)
}

@MainActor
@Test(.timeLimit(.minutes(1)))
func aLateScanAnswersTheNextTickAndTheTickAfterScansAgain() async throws {
    let gate = ScanGate()
    let (h, _) = try scriptedHarness(scanGate: gate)
    defer { h.cleanUp() }
    h.store.scanDeadline = 0.05
    h.snapshots.set(h.busy(1))

    await h.store.tickNow()
    #expect(h.store.snapshot.scanFailed)
    #expect(h.store.scanIsLate)
    await tick(h)
    #expect(gate.count == 1)

    // The stuck scan answers with one session; by the next tick two are working.
    gate.release()
    for _ in 0..<500 where h.store.scanIsLate {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(!h.store.scanIsLate)
    h.snapshots.set(h.busy(2))
    await tick(h)
    #expect(gate.count == 1, "the late answer stands for this tick")
    #expect(h.store.snapshot.sessions.count == 1)
    #expect(!h.store.snapshot.scanFailed)
    #expect(h.log.lines.contains { $0.hasPrefix("scan: the late scan returned") })

    await tick(h)
    #expect(gate.count == 2, "a new scan once the late answer is used")
    #expect(h.store.snapshot.sessions.count == 2)
}

@MainActor
@Test(.timeLimit(.minutes(1)))
func aStuckScanKeepsTheLastAnsweredSessionsForTheHoldsForABoundedTime() async throws {
    let gate = ScanGate(held: 2)
    gate.release(1)
    let (h, power) = try scriptedHarness(scanGate: gate)
    defer {
        gate.release(2)
        h.cleanUp()
    }
    h.snapshots.set(h.busy(1))

    // The first scan answers under the normal deadline, so a slow machine cannot make it blind.
    let on = try #require(await h.store.respond(to: .setLidAwake(on: true, scope: .agents)).status)
    #expect(on.lidAwake?.state == "holding")
    #expect(!h.store.snapshot.scanFailed)
    #expect(power.acquires.count == 1)
    #expect(h.store.policy.idleAssertionHeld)
    h.store.scanDeadline = 0.05

    // The next scan sticks for far longer than the lid-closed tail: the last answered picture
    // still holds the Mac awake, and the end action stays blocked.
    var waited: TimeInterval = 0
    while waited < 4 * Tunables.lidAwakeTail {
        await tick(h, seconds: 30)
        waited += 30
    }
    #expect(gate.count == 2, "no second scan while the first one is stuck")
    #expect(h.store.snapshot.scanFailed)
    #expect(h.store.snapshot.sessions.count == 1)
    #expect(h.store.policy.lidAwake == .holding)
    #expect(power.releases.isEmpty)
    #expect(h.store.policy.idleAssertionHeld)

    // A guard still fires on fresh readings.
    power.with { $0.onBattery = true; $0.batteryPercent = 3 }
    await tick(h)
    #expect(h.store.policy.lidAwake == .releasedBattery(percent: 3))
    #expect(power.releases.count == 1)
    power.with { $0.onBattery = false; $0.batteryPercent = 100 }
    await tick(h)
    #expect(h.store.policy.lidAwake == .holding)

    // Past the memory of a blind scan the picture is dropped and the holds end after their tail.
    while waited < AppStore.blindScanMemory + 2 * Tunables.lidAwakeTail {
        await tick(h, seconds: 30)
        waited += 30
    }
    #expect(h.store.snapshot.sessions.isEmpty)
    #expect(h.store.policy.lidAwake == .ready)
    #expect(!h.store.policy.idleAssertionHeld)
}

// MARK: Watchdog heartbeat

@MainActor
@Test func theHeartbeatIsTouchedOnEveryTickWhileTheHoldIsOurs() async throws {
    let (h, _) = try scriptedHarness()
    defer { h.cleanUp() }
    let heartbeat = h.store.dependencies.paths.sleepDisabledHeartbeat.path(percentEncoded: false)

    await h.store.tickNow()
    #expect(!FileManager.default.fileExists(atPath: heartbeat), "nothing owned, nothing touched")

    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    await tick(h)
    let old = Date(timeIntervalSinceNow: -600)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: heartbeat)
    await tick(h)
    let touched = try #require(try FileManager.default.attributesOfItem(atPath: heartbeat)[.modificationDate] as? Date)
    #expect(touched.timeIntervalSinceNow > -60)
}

@MainActor
@Test func aHoldTheWatchdogReleasedIsAskedForAgainThroughTheController() async throws {
    let (h, power) = try scriptedHarness()
    defer { h.cleanUp() }
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(power.acquires.count == 1)

    // The app was frozen long enough for the watchdog to give the hold back.
    power.releaseAsTheWatchdog()
    await tick(h)
    #expect(power.acquires.count == 2, "the controller is asked again and reads the value back")
    #expect(h.store.readings.sleepDisabled)
    #expect(h.log.lines.contains { $0.hasPrefix("lid-awake: the ownership flag is gone while holding") })
    for _ in 0..<5 { await tick(h) }
    #expect(power.acquires.count == 2)
}

// MARK: Features F1 to F11, app side

/// The system doubles a parity test may want to look at afterwards.
private struct AppExtras {
    var providers: [any AgentProviding] = []
    var sleeper = RecordingSystemSleep()
    var displayHold = RecordingDisplayHold()
    var screenLocker = RecordingScreenLocker(passwordRequiredImmediately: false)
}

/// Remembers the words of each notification, which `RecordingNotifier` does not keep.
private final class TextNotifier: Notifying {
    private let state = Locked<(texts: [NotificationText], requests: Int)>(([], 0))
    let answer: NotificationAuthorization

    init(answer: NotificationAuthorization = .authorized) { self.answer = answer }

    func authorization() async -> NotificationAuthorization { state.withLock { $0.requests } > 0 ? answer : .notDetermined }
    func requestAuthorization() async -> NotificationAuthorization {
        state.withLock { $0.requests += 1 }
        return answer
    }
    func post(_ event: NotificationEvent, text: NotificationText) async { state.withLock { $0.texts.append(text) } }
    func setClickHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {}

    var texts: [NotificationText] { state.withLock { $0.texts } }
    var requests: Int { state.withLock { $0.requests } }
}

/// A provider that adds one Codex session.
private struct CodexProvider: AgentProviding {
    let now: Date
    func scan(_ context: AgentScanContext) -> AgentProviderResult {
        AgentProviderResult(sessions: [
            AgentSession(
                id: "codex-1", pid: 900, name: "billing-service", status: .busy, since: now - 30, cwd: "/tmp/billing",
                kind: .codex, source: .rollout)
        ], claimedPIDs: [900])
    }
}

@MainActor
@Test func theNewRequestsAreAnswered() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    let config = try #require(await h.store.respond(to: .config).config)
    #expect(config.app == .running)
    #expect(config.value(.grace) == .number(120))
    #expect(config.settings.count == ConfigKey.allCases.count)

    let set = await h.store.respond(to: .setConfig(try ConfigAssignment(.grace, .number(300))))
    #expect(set.ok)
    #expect(set.config != nil, "a setConfig reply carries every setting after it")
    #expect(set.status != nil)

    for request: ControlRequest in [.startManualHold(.duration(3600)), .stopManualHold] {
        let reply = await h.store.respond(to: request)
        #expect(reply.ok, "\(request.name)")
        #expect(reply.status != nil, "\(request.name)")
    }
}

@MainActor
@Test func armingForSleepNeverAsksForTheAutomationConsent() async throws {
    let consent = BlockingConsent()
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(.wouldPrompt), consent: consent)
    defer { h.cleanUp() }
    // An explicit action on the request.
    let reply = await h.store.respond(to: .armShutdown(grace: nil, action: .sleep))
    #expect(reply.ok)
    #expect(reply.automationConsent == nil)
    #expect(reply.status?.shutdown?.state == "waitingForAgent")
    _ = await h.store.respond(to: .disarmShutdown)
    // The setting, from the panel switch.
    await h.store.execute(.saveSettings(Settings(endAction: .sleep)))
    h.store.actions.setShutdownArmed(true)
    await tick(h)
    try await Task.sleep(for: .milliseconds(50))
    #expect(consent.callCount == 0)
    // Nor does the panel warn about a consent the sleep does not need.
    #expect(h.store.popover.shutdown != .disarmed)
    #expect(h.store.popover.automationConsentIssue == nil)
}

@MainActor
@Test func theEndActionCannotChangeDuringTheCountdown() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 10))
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.store.endActionLocked)
    #expect(h.store.popover.endActionLocked)
    #expect(h.store.settingsState.endActionLocked)
    #expect(h.countdown.shownKind == .endAction(.shutdown))
    #expect(h.countdown.shownSound == true)

    let refused = await h.store.respond(to: .setConfig(.endAction(.sleep)))
    #expect(!refused.ok)
    #expect(refused.error?.code == .refused)
    #expect(refused.error?.message == L10n.current.endActionLocked)
    let rearm = await h.store.respond(to: .armShutdown(grace: nil, action: .sleep))
    #expect(rearm.error?.code == .refused)
    // The same action is not a change: answered normally.
    #expect(await h.store.respond(to: .setConfig(.endAction(.shutdown))).ok)

    // From the selector or the window: nothing is queued.
    h.store.actions.setEndAction(.sleep)
    #expect(!h.store.pendingCommands.contains(.setConfig(.endAction(.sleep))))
}

@MainActor
@Test func aNotificationFollowsItsSwitchesAndNamesTheSessionUnlessHidden() async throws {
    let notifier = TextNotifier()
    let h = try Harness(notifier: notifier)
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    await tick(h)
    let waiting = NotificationEvent.sessionWaiting(sessionID: "s0", name: nil)

    // The master switch is off by default: nothing is posted, the log says so without a name.
    await h.store.execute(.notify(waiting))
    #expect(notifier.texts.isEmpty)

    await h.store.execute(.saveSettings(Settings(notificationsEnabled: true)))
    await h.store.execute(.notify(waiting))
    // The project folder (cwd /tmp/p0), never the session's title ("session 0").
    #expect(notifier.texts.last?.body.contains("“p0”") == true, "the app fills the folder the policy left out")
    #expect(notifier.texts.last?.body.contains("session 0") == false)

    await h.store.execute(.saveSettings(Settings(notificationsEnabled: true, notificationsHideNames: true)))
    await h.store.execute(.notify(waiting))
    #expect(notifier.texts.count == 2)
    #expect(notifier.texts.last?.body.contains("p0") == false)

    await h.store.execute(.saveSettings(Settings(notificationsEnabled: true, notifyWaiting: false)))
    await h.store.execute(.notify(waiting))
    await h.store.execute(.notify(.allAgentsFinished))
    #expect(notifier.texts.count == 3, "its own toggle off, the waiting one is skipped; every-agent-done is not")
    #expect(!h.log.lines.contains { $0.contains("session 0") }, "a session name never reaches the log")
}

@Test func aDryRunNotificationIsALogLineWithoutAName() async {
    let log = MemoryEventLog()
    let notifier = LoggingNotifier(log: log)
    let event = NotificationEvent.sessionWaiting(sessionID: "s1", name: "Secret project")
    await notifier.post(event, text: event.text(hideSessionNames: false))
    #expect(log.lines == ["dry-run: notification sessionWaiting s1"])
    #expect(await notifier.requestAuthorization() == .unavailable)
}

@MainActor
@Test func onlyTheSettingsSwitchAsksForThePermissionAndARefusalIsShown() async throws {
    let notifier = TextNotifier(answer: .denied)
    let h = try Harness(notifier: notifier)
    defer { h.cleanUp() }
    _ = h.store.start()
    defer { h.store.stop() }
    for _ in 0..<3 { await tick(h) }
    await h.store.refreshNotificationAuthorization()
    _ = await h.store.doctorReport()
    #expect(notifier.requests == 0, "ticks, doctor and reads never ask")
    #expect(h.store.notificationAuthorization == .notDetermined)

    await h.store.setNotifications(true)
    #expect(notifier.requests == 1)
    #expect(h.store.notificationAuthorization == .denied)
    #expect(h.store.pendingCommands.contains(.setConfig(try ConfigAssignment(.notifications, .bool(true)))))
    // A later read that says "not asked" does not hide the refusal seen in this run.
    await h.store.refreshNotificationAuthorization()
    #expect(h.store.notificationAuthorization == .denied)
}

@MainActor
@Test func notNowHidesTheHintAndIsSaved() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    await tick(h)
    #expect(h.store.popover.showsNotificationHint)
    h.store.actions.dismissNotificationHint()
    #expect(!h.store.popover.showsNotificationHint, "gone at once, before the tick")
    await tick(h)
    #expect(h.store.settings.notificationHintDismissed)
    #expect(!h.store.popover.showsNotificationHint)
    #expect(Settings.load(from: try #require(UserDefaults(suiteName: h.suite))).notificationHintDismissed)
}

@MainActor
@Test func aRowClickAsksForTheOwnerAppOfItsProcess() async throws {
    let activator = RecordingApplicationActivator()
    let h = try Harness(activator: activator)
    defer { h.cleanUp() }
    h.store.actions.showSessionApp(4410)
    h.store.actions.showSessionApp(0)
    #expect(activator.activated == [4410])
}

@MainActor
@Test func theNewEffectsReachTheirSeams() async throws {
    let extras = AppExtras()
    let h = try Harness(extras: extras)
    defer { h.cleanUp() }
    await h.store.execute(.holdDisplayAssertion(true))
    await h.store.execute(.holdDisplayAssertion(false))
    #expect(extras.displayHold.history == [true, false])
    await h.store.execute(.lockScreen)
    #expect(extras.screenLocker.locks == 1)
    await h.store.execute(.sleep)
    for _ in 0..<50 where extras.sleeper.requests == 0 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(extras.sleeper.requests == 1)
    #expect(h.log.lines.contains("end action: sleep (dry run)"))
}

@MainActor
@Test func providersAreMergedIntoEachTick() async throws {
    let h = try Harness(extras: AppExtras(providers: [CodexProvider(now: Date(timeIntervalSince1970: 1_800_000_000))]))
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    await tick(h)
    #expect(h.store.snapshot.sessions.map(\.id) == ["s0", "codex-1"])
    #expect(h.store.popover.showsToolBadges)
    #expect(h.store.popover.sessions.contains { $0.kind == .codex && $0.source == .rollout })
}

@MainActor
@Test func doctorReportsTheNewRows() async throws {
    let h = try Harness(notifier: RecordingNotifier(authorization: .authorized))
    defer { h.cleanUp() }
    let doctor = await h.store.doctorReport()
    #expect(doctor.notificationAuthorization == .authorized)
    #expect(doctor.claudeRoots == [h.store.dependencies.paths.claudeDirectory.path(percentEncoded: false)])
    #expect(doctor.passwordRequiredImmediately == false)
    #expect(doctor.notes.contains(L10n.current.lockWithoutPasswordNote), "lock on lid close is on by default")
}

@MainActor
@Test func theSystemNotifierStaysAwayFromTheCentreOutsideAnAppBundle() async {
    #expect(!SystemNotifier.canUseCenter(bundle: .main))
    let notifier = SystemNotifier()
    #expect(await notifier.authorization() == .unavailable)
    #expect(await notifier.requestAuthorization() == .unavailable)
    #expect(SystemNotifier.map(.denied) == .denied)
    #expect(SystemNotifier.map(.provisional) == .authorized)
}

@MainActor
@Test(arguments: [false, true])
func theSleepIsNotAskedForWhenTheReleaseBeforeItFailed(permissionMissing: Bool) async throws {
    let extras = AppExtras()
    let notifier = TextNotifier()
    let (h, power) = try scriptedHarness(notifier: notifier, extras: extras)
    defer { h.cleanUp() }
    await h.store.execute(.saveSettings(Settings(endAction: .sleep, notificationsEnabled: true)))
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: nil))
    #expect(h.store.readings.sleepDisabled)
    power.with { if permissionMissing { $0.releaseNeedsPermission = true } else { $0.releaseSticks = true } }

    // What the policy emits when the sleep countdown reaches zero during a lid hold.
    await h.store.execute(.setSleepDisabled(false))
    await h.store.execute(.sleep)
    try await Task.sleep(for: .milliseconds(50))
    #expect(extras.sleeper.requests == 0, "pmset sleepnow obeys SleepDisabled: not asked")
    #expect(h.log.lines.contains("end action: sleep skipped, SleepDisabled still reads 1"))
    #expect(notifier.texts.map(\.body) == [L10n.current.notificationBody(.endActionCancelled(action: .sleep, reason: .sleepBlocked), name: nil)])

    // A release that takes lets the sleep through.
    power.with { $0.releaseNeedsPermission = false; $0.releaseSticks = false }
    await h.store.execute(.setSleepDisabled(false))
    await h.store.execute(.sleep)
    for _ in 0..<50 where extras.sleeper.requests == 0 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(extras.sleeper.requests == 1)
}

// MARK: Lid time limit across a crash relaunch

@MainActor
private func lidHarness(record: LidHoldRecord?, settings: Settings) throws -> Harness {
    try Harness(prepare: { paths, defaults in
        settings.save(to: defaults)
        try record?.write(to: paths.lidHoldRecord)
    })
}

@MainActor
@Test func aCrashRelaunchKeepsTheLidHoldCount() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let record = LidHoldRecord(since: now - 11 * 3600 - 1800, timeLimitReached: false, bootTime: Harness.boot)
    let h = try lidHarness(record: record, settings: Settings(lidAwake: true, lidAwakeScope: .always, lidHoldCapHours: 12))
    defer { h.cleanUp() }
    await tick(h)
    #expect(h.store.policy.lidAwake == .holding)
    #expect(h.store.policy.lidHoldSince == record.since, "the count goes on from before the crash")
    await tick(h, seconds: 1800)
    #expect(h.store.policy.lidAwake == .releasedTimeLimit)
    #expect(LidHoldRecord.read(from: h.store.dependencies.paths.lidHoldRecord)?.timeLimitReached == true)
}

@MainActor
@Test func aCrashRelaunchAfterTheLimitStaysReleased() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let record = LidHoldRecord(since: now - 13 * 3600, timeLimitReached: true, bootTime: Harness.boot)
    let h = try lidHarness(record: record, settings: Settings(lidAwake: true, lidAwakeScope: .always, lidHoldCapHours: 12))
    defer { h.cleanUp() }
    for _ in 0..<3 { await tick(h) }
    #expect(h.store.policy.lidAwake == .releasedTimeLimit)
    #expect(!h.log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1"))
    // Turning the switch on again starts a new count, as without the crash.
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(h.store.policy.lidAwake == .holding)
    #expect(LidHoldRecord.read(from: h.store.dependencies.paths.lidHoldRecord)?.timeLimitReached == false)
}

@MainActor
@Test func aRecordFromAnotherBootOrWithTheSwitchOffIsDropped() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let oldBoot = LidHoldRecord(since: now - 13 * 3600, timeLimitReached: true, bootTime: Harness.boot - 86_400)
    let h = try lidHarness(record: oldBoot, settings: Settings(lidAwake: true, lidAwakeScope: .always, lidHoldCapHours: 12))
    defer { h.cleanUp() }
    await tick(h)
    #expect(h.store.policy.lidAwake == .holding)
    #expect(h.store.policy.lidHoldSince == h.store.dependencies.clock.now())

    let sameBoot = LidHoldRecord(since: now - 13 * 3600, timeLimitReached: true, bootTime: Harness.boot)
    let off = try lidHarness(record: sameBoot, settings: Settings(lidAwake: false))
    defer { off.cleanUp() }
    #expect(!FileManager.default.fileExists(atPath: off.store.dependencies.paths.lidHoldRecord.path(percentEncoded: false)))
}

@MainActor
@Test func theRecordFollowsTheHoldAndACleanQuitRemovesIt() async throws {
    let h = try lidHarness(record: nil, settings: Settings(lidAwake: true, lidAwakeScope: .always))
    defer { h.cleanUp() }
    let url = h.store.dependencies.paths.lidHoldRecord
    _ = h.store.start()
    await tick(h)
    let written = try #require(LidHoldRecord.read(from: url))
    #expect(written.since == h.store.policy.lidHoldSince && !written.timeLimitReached && written.bootTime == Harness.boot)
    _ = await h.store.respond(to: .setLidAwake(on: false, scope: nil))
    #expect(LidHoldRecord.read(from: url) == nil, "the hold ended")
    _ = await h.store.respond(to: .setLidAwake(on: true, scope: .always))
    #expect(LidHoldRecord.read(from: url) != nil)
    h.store.stop()
    #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
}

@Test func theBootTimeReadsAndARecordRoundTrips() throws {
    let boot = try #require(SystemBoot.time())
    #expect(boot < Date() && boot > Date(timeIntervalSince1970: 1_600_000_000))
    let record = LidHoldRecord(since: Date(timeIntervalSince1970: 1_800_000_000), timeLimitReached: true, bootTime: boot)
    let url = FileManager.default.temporaryDirectory.appending(path: "lt-lid-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try record.write(to: url)
    let read = try #require(LidHoldRecord.read(from: url))
    #expect(read.since == record.since && read.timeLimitReached)
    #expect(read.isFromBoot(boot) && !read.isFromBoot(boot + 5) && !read.isFromBoot(nil))
}

@MainActor
@Test func doctorNamesAClaudeFolderLeftUnread() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    var snapshot = Snapshot.empty(at: h.clock.now())
    snapshot.skippedClaudeRoots = ["/Volumes/External/claude"]
    h.snapshots.set(snapshot)
    await tick(h)
    let doctor = await h.store.doctorReport()
    #expect(doctor.notes.contains(L10n.current.skippedClaudeRootNote(path: "/Volumes/External/claude")))
}

@MainActor
@Test func doctorNamesACodexFolderLeftUnread() async throws {
    let h = try Harness()
    defer { h.cleanUp() }
    var snapshot = Snapshot.empty(at: h.clock.now())
    snapshot.skippedCodexRoots = ["/Volumes/External/codex"]
    h.snapshots.set(snapshot)
    await tick(h)
    let doctor = await h.store.doctorReport()
    #expect(doctor.notes.contains(Language.english.strings.skippedCodexRootNote(path: "/Volumes/External/codex")))
    let french = await h.store.doctorReport(language: .french)
    #expect(french.notes.contains(Language.french.strings.skippedCodexRootNote(path: "/Volumes/External/codex")))
}

@MainActor
@Test func notificationsCannotBeTurnedOnFromTheSocketBeforeMacOSWasAsked() async throws {
    let notifier = TextNotifier()
    let h = try Harness(notifier: notifier)
    defer { h.cleanUp() }
    let on = try ConfigAssignment(.notifications, .bool(true))
    let refused = await h.store.respond(to: .setConfig(on))
    #expect(!refused.ok && refused.error?.code == .refused)
    #expect(refused.error?.message == L10n.current.notificationsNeedSettingsReply)
    #expect(!h.store.settings.notificationsEnabled)
    #expect(h.store.popover.showsNotificationHint, "the panel still offers them")
    #expect(notifier.requests == 0, "the socket never asks macOS")

    // Once the Settings window asked, the socket may switch them off and on again.
    await h.store.setNotifications(true)
    await tick(h)
    #expect(h.store.settings.notificationsEnabled && notifier.requests == 1)
    #expect(await h.store.respond(to: .setConfig(try ConfigAssignment(.notifications, .bool(false)))).ok)
    #expect(await h.store.respond(to: .setConfig(on)).ok)
    #expect(h.store.settings.notificationsEnabled && notifier.requests == 1)
}

// MARK: Shutdown that will be a sleep

@MainActor
@Test(arguments: [AppleEventPermission.denied, .unknown])
func aShutdownWithoutTheConsentCountsDownAsASleepAndEverythingSaysSleep(_ permission: AppleEventPermission) async throws {
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(permission), consent: BlockingConsent())
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    let reply = await h.store.respond(to: .armShutdown(grace: 10))
    let sentence = permission == .denied ? AutomationConsent.deniedWarning : AutomationConsent.notGrantedWarning
    #expect(reply.warning == sentence)
    #expect(reply.status?.shutdown?.willSleep == true)
    #expect(reply.status?.shutdown?.endAction == .shutdown)
    #expect(reply.status?.shutdown?.detail.contains("sleeps") == true)
    #expect(h.store.popover.endActionWillSleep)
    #expect(h.store.popover.automationConsentLine == sentence)
    #expect(h.store.popover.shutdownDetail.contains("sleeps"))

    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.store.popover.countdownSecondsLeft != nil)
    #expect(h.countdown.shownKind == .endAction(.sleep))
    #expect(h.store.popover.countdownKind == .endAction(.sleep))
    #expect(h.store.popover.shutdownDetail.hasPrefix("going to sleep in"))
    // The chosen action is still shut down: the selector and the setting do not move.
    #expect(h.store.settings.endAction == .shutdown)
}

@MainActor
@Test func aShutdownWithTheConsentGrantedKeepsItsWords() async throws {
    let h = try Harness(dryRun: false, shutdown: PermissionExecutor(.granted), consent: BlockingConsent())
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    let reply = await h.store.respond(to: .armShutdown(grace: 10))
    #expect(reply.warning == nil)
    #expect(reply.status?.shutdown?.willSleep == false)
    #expect(reply.status?.shutdown?.detail.contains("shuts down") == true)
    #expect(!h.store.popover.endActionWillSleep)
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.countdown.shownKind == .endAction(.shutdown))
    #expect(h.store.popover.automationConsentLine == nil)
}

@MainActor
@Test func aPermissionGrantedDuringTheCountdownReachesTheAlertAtTheNextTick() async throws {
    let executor = PermissionExecutor(.denied)
    let h = try Harness(dryRun: false, shutdown: executor, consent: BlockingConsent())
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 10))
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.countdown.shownKind == .endAction(.sleep))

    // Granted in System Settings while the alert is up: one tick, far less than the 60 s between
    // two ordinary permission reads, and the alert says what the executor will now do.
    executor.set(.granted)
    await tick(h)
    #expect(h.store.automationPermission == .granted)
    #expect(h.countdown.shownKind == .endAction(.shutdown))
    #expect(h.store.popover.countdownKind == .endAction(.shutdown))
}

@MainActor
@Test func aPermissionRevokedDuringTheCountdownReachesTheAlertAtTheNextTick() async throws {
    let executor = PermissionExecutor(.granted)
    let h = try Harness(dryRun: false, shutdown: executor, consent: BlockingConsent())
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 10))
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.countdown.shownKind == .endAction(.shutdown))

    executor.set(.denied)
    await tick(h)
    #expect(h.countdown.shownKind == .endAction(.sleep))
    #expect(h.store.popover.countdownKind == .endAction(.sleep))
}

@MainActor
@Test func aPermissionChangedWhileArmedIsReadAtTheNextTickToo() async throws {
    let executor = PermissionExecutor(.denied)
    let h = try Harness(dryRun: false, shutdown: executor, consent: BlockingConsent())
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 10))
    await tick(h)
    #expect(h.store.popover.endActionWillSleep)
    executor.set(.granted)
    await tick(h)
    #expect(!h.store.popover.endActionWillSleep)
}

@MainActor
@Test func theConsentDialogAnsweredDuringTheCountdownReachesTheAlertAtOnce() async throws {
    let executor = PermissionExecutor(.wouldPrompt)
    let consent = BlockingConsent(answer: .granted)
    let h = try Harness(dryRun: false, shutdown: executor, consent: consent)
    defer {
        consent.release.signal()
        h.cleanUp()
    }
    h.snapshots.set(h.busy())
    _ = await h.store.respond(to: .armShutdown(grace: 10))
    await waitUntil { consent.callCount == 1 }
    h.snapshots.set(.empty(at: h.clock.now()))
    for _ in 0..<6 { await tick(h) }
    #expect(h.countdown.shownKind == .endAction(.sleep))

    // The owner answers the dialog; no tick runs before the alert is checked.
    executor.set(.granted)
    consent.release.signal()
    await waitUntil { !h.store.consentRequestInFlight }
    #expect(h.countdown.shownKind == .endAction(.shutdown))
}

@MainActor
@Test func aDryRunShutdownKeepsItsWordsWhateverTheConsentSays() async throws {
    let h = try Harness(dryRun: true, shutdown: PermissionExecutor(.unknown))
    defer { h.cleanUp() }
    h.snapshots.set(h.busy())
    let reply = await h.store.respond(to: .armShutdown(grace: 10))
    #expect(reply.warning == nil)
    #expect(reply.status?.shutdown?.willSleep == false)
    #expect(!h.store.popover.endActionWillSleep)
}
