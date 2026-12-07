import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@Suite struct ShutdownTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    private struct Rig {
        let executor: SystemShutdownExecutor
        let log: MemoryEventLog
        let runner: RecordingRunner
        let events: FakeAppleEvents
        let power: DryRunPowerController
        /// How many helpers had been spawned when the Apple event was sent.
        let spawnedAtSend: Box
    }

    final class Box: Sendable {
        private let value = Locked<Int?>(nil)
        func set(_ count: Int) { value.withLock { $0 = count } }
        var count: Int? { value.withLock { $0 } }
    }

    /// What the SleepDisabled reset of tier 1 does.
    enum ResetBehaviour { case works, readsBackOne, throwsError }

    /// Delegates to a dry-run controller and runs `onWrite` inside the SleepDisabled write, to
    /// land a cancel while tier 1 is still running.
    private final class WriteHookPower: PowerControlling {
        let base: DryRunPowerController
        let onWrite: @Sendable () -> Void
        let reset: ResetBehaviour
        init(base: DryRunPowerController, onWrite: @escaping @Sendable () -> Void, reset: ResetBehaviour = .works) {
            self.base = base
            self.onWrite = onWrite
            self.reset = reset
        }
        func readings() -> PowerReadings { base.readings() }
        func privilegeStatus() -> PrivilegeStatus { base.privilegeStatus() }
        func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite {
            defer { onWrite() }
            switch reset {
            case .works: return try base.setSleepDisabled(disabled)
            case .readsBackOne: return SleepDisabledWrite(requested: disabled, actual: true, dryRun: false)
            case .throwsError: throw PowerControlError.permissionMissing
            }
        }
        func setIdleAssertion(_ held: Bool) throws { try base.setIdleAssertion(held) }
        func reconcileAtLaunch(wantSleepDisabled: Bool) throws { try base.reconcileAtLaunch(wantSleepDisabled: wantSleepDisabled) }
        func releaseForQuit() throws { try base.releaseForQuit() }
        func installPrivilegeRule() throws { try base.installPrivilegeRule() }
        func removePrivilegeRule() throws { try base.removePrivilegeRule() }
    }

    private func rig(
        privilege: PrivilegeStatus, permission: AppleEventPermission = .granted,
        results: [ExternalCommand: CommandResult] = [:], eventFailure: AppleEventSendError? = nil,
        onWrite: @escaping @Sendable () -> Void = {}, onSpawn: @escaping @Sendable () -> Void = {},
        onRun: @escaping @Sendable (ExternalCommand) -> Void = { _ in }, reset: ResetBehaviour = .works
    ) -> Rig {
        let clock = ManualWallClock(start)
        let log = MemoryEventLog()
        let power = DryRunPowerController(log: log, base: PowerReadings(onBattery: false, batteryPercent: nil, thermal: .nominal, lidClosed: false, sleepDisabled: true), privilege: privilege)
        let runner = RecordingRunner(clock: clock, results: results, onRun: onRun, onSpawn: onSpawn)
        let spawnedAtSend = Box()
        let events = FakeAppleEvents(clock: clock, failure: eventFailure, answer: permission) {
            spawnedAtSend.set(runner.spawned.count)
        }
        let executor = SystemShutdownExecutor(
            power: WriteHookPower(base: power, onWrite: onWrite, reset: reset), log: log, fallbackDelay: 90, runner: runner, appleEvents: events,
            appPath: "/Users/me/Applications/Last Track.app", logPath: "/Users/me/Library/Logs/LastTrack/lasttrack.log")
        return Rig(executor: executor, log: log, runner: runner, events: events, power: power, spawnedAtSend: spawnedAtSend)
    }

    // MARK: Delivered

    @Test(arguments: [PrivilegeStatus.installed, .missing])
    func aDeliveredEventHandsTheFollowUpToAHelperSpawnedFirst(_ privilege: PrivilegeStatus) async {
        let r = rig(privilege: privilege)

        let results = await r.executor.execute(cancellation: ShutdownCancellation())

        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .fallbackHelper])
        #expect(results[0].outcome == .performed)
        #expect(results[1].outcome == .performed)
        #expect(results[2].outcome == .delegated(pid: 4242))
        #expect(results.delegatedHelperPID == 4242)
        #expect(!r.power.readings().sleepDisabled, "SleepDisabled reset before anything else")
        #expect(r.spawnedAtSend.count == 1, "the helper exists before loginwindow can quit the app")
        #expect(r.runner.spawned == [r.executor.fallbackCommand])
        #expect(r.runner.commands.isEmpty, "no sleepnow from the app")
        #expect(r.runner.terminated.isEmpty)
    }

    @Test(arguments: [PrivilegeStatus.installed, .missing, .unknown])
    func aFailedSendTerminatesTheHelperThenOnlySleeps(_ privilege: PrivilegeStatus) async {
        let r = rig(privilege: privilege, eventFailure: AppleEventSendError(code: -1743))

        let results = await r.executor.execute(cancellation: ShutdownCancellation())

        #expect(r.runner.terminated == [4242])
        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .sleepNow])
        #expect(results[1].outcome == .failed("AppleEventSendError(code: -1743)"))
        #expect(results.delegatedHelperPID == nil)
        #expect(r.runner.commands == [PowerCommands.sleepNow], "a sleep, never a forced shutdown")
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .performed))
    }

    // MARK: Not sent

    @Test(arguments: [AppleEventPermission.wouldPrompt, .denied, .unknown], [PrivilegeStatus.installed, .missing, .unknown])
    func withoutAGrantedConsentTheMacOnlySleeps(_ permission: AppleEventPermission, _ privilege: PrivilegeStatus) async {
        let r = rig(privilege: privilege, permission: permission)

        let results = await r.executor.execute(cancellation: ShutdownCancellation())

        #expect(r.events.sentAt.isEmpty)
        #expect(r.runner.spawned.isEmpty, "no helper when nothing was sent")
        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .sleepNow])
        #expect(results[1].outcome == .skipped("consent \(permission.rawValue)"))
        #expect(r.runner.commands == [PowerCommands.sleepNow], "a sleep, never a forced shutdown")
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .performed))
    }

    @Test(arguments: [ResetBehaviour.readsBackOne, .throwsError], [AppleEventPermission.denied, .unknown, .granted])
    func aSleepAfterAFailedResetIsRecordedAsPossiblyBlocked(_ reset: ResetBehaviour, _ permission: AppleEventPermission) async {
        let r = rig(
            privilege: .installed, permission: permission,
            eventFailure: permission == .granted ? AppleEventSendError(code: -1743) : nil, reset: reset)

        let results = await r.executor.execute(cancellation: ShutdownCancellation())

        #expect(results.first?.isFailure == true, "the reset is reported as failed")
        #expect(r.runner.commands == [PowerCommands.sleepNow], "the sleep is still asked for, once, and nothing is retried")
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .failed(SystemShutdownExecutor.sleepMayBeBlocked)))
        #expect(SystemShutdownExecutor.sleepMayBeBlocked.contains("may still be awake"))
        #expect(r.log.lines.contains { $0.contains("may still be awake") })
    }

    @Test func aFailedResetFollowedByAFailedSleepKeepsTheCommandsOwnFailure() async {
        let r = rig(
            privilege: .installed, permission: .denied, results: [PowerCommands.sleepNow: CommandResult(status: 1)],
            reset: .readsBackOne)
        let results = await r.executor.execute(cancellation: ShutdownCancellation())
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .failed("exit 1")))
    }

    @Test func aDeliveredEventAfterAFailedResetStillHandsTheFollowUpToTheHelper() async {
        let r = rig(privilege: .installed, reset: .readsBackOne)
        let results = await r.executor.execute(cancellation: ShutdownCancellation())
        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .fallbackHelper])
        #expect(results.first?.isFailure == true)
        #expect(results.delegatedHelperPID == 4242)
    }

    @Test(arguments: [AppleEventPermission.denied, .granted])
    func theResetComesBeforeTheSleep(_ permission: AppleEventPermission) async {
        let order = Locked<[String]>([])
        let r = rig(
            privilege: .installed, permission: permission,
            eventFailure: permission == .granted ? AppleEventSendError(code: -1743) : nil,
            onWrite: { order.withLock { $0.append("resetSleepDisabled") } },
            onRun: { command in order.withLock { $0.append(command.commandLine) } })

        _ = await r.executor.execute(cancellation: ShutdownCancellation())

        #expect(order.withLock { $0 } == ["resetSleepDisabled", PowerCommands.sleepNow.commandLine])
    }

    @Test func aFailedSleepIsReportedAndNothingElseIsTried() async {
        let r = rig(privilege: .installed, permission: .denied, results: [PowerCommands.sleepNow: CommandResult(status: 1)])
        let results = await r.executor.execute(cancellation: ShutdownCancellation())
        #expect(r.runner.commands == [PowerCommands.sleepNow])
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .failed("exit 1")))
    }

    @Test func noTierForcesAShutdown() {
        #expect(ShutdownTier(rawValue: "sudoShutdown") == nil)
        #expect(!SudoersRule.allowedCommands.contains { $0.contains("shutdown") })
    }

    // MARK: Cancelled while the tiers run

    @Test(arguments: [AppleEventPermission.granted, .denied])
    func aCancelDuringTheResetStopsEveryTierAfterIt(_ permission: AppleEventPermission) async {
        let cancellation = ShutdownCancellation()
        let r = rig(privilege: .installed, permission: permission, onWrite: { cancellation.cancel() })

        let results = await r.executor.execute(cancellation: cancellation)

        #expect(r.runner.spawned.isEmpty, "no follow-up helper after a cancel")
        #expect(r.events.sentAt.isEmpty, "no kAEShutDown after a cancel")
        #expect(r.runner.commands.isEmpty, "no sleepnow after a cancel")
        #expect(results.delegatedHelperPID == nil)
        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent])
        #expect(results[1].outcome == .skipped("cancelled"))
    }

    @Test func aCancelWhileTheHelperIsSpawnedTerminatesItAndSendsNothing() async {
        let cancellation = ShutdownCancellation()
        let r = rig(privilege: .installed, onSpawn: { cancellation.cancel() })

        let results = await r.executor.execute(cancellation: cancellation)

        #expect(r.runner.spawned.count == 1)
        #expect(r.runner.terminated == [4242])
        #expect(r.events.sentAt.isEmpty)
        #expect(r.runner.commands.isEmpty)
        #expect(results.delegatedHelperPID == nil)
        #expect(results.last == ShutdownTierResult(tier: .appleEvent, outcome: .skipped("cancelled")))
    }

    @Test func aCancelAfterAFailedSendRunsNoSleep() async {
        let cancellation = ShutdownCancellation()
        let r = rig(privilege: .installed, eventFailure: AppleEventSendError(code: -1743))
        // The send fails; the cancel lands before the sleep would run.
        let events = FakeAppleEvents(clock: r.runner.clock, failure: AppleEventSendError(code: -1743)) { cancellation.cancel() }
        let executor = SystemShutdownExecutor(
            power: r.power, log: MemoryEventLog(), fallbackDelay: 90, runner: r.runner, appleEvents: events,
            appPath: "/A.app", logPath: "/l.log")

        let results = await executor.execute(cancellation: cancellation)

        #expect(r.runner.terminated == [4242])
        #expect(r.runner.commands.isEmpty, "no sleepnow after a cancel")
        #expect(results.last == ShutdownTierResult(tier: .sleepNow, outcome: .skipped("cancelled")))
    }

    @Test func permissionProbeIsDelegated() {
        #expect(rig(privilege: .installed).executor.appleEventPermission() == .granted)
    }

    // MARK: The follow-up script (never run)

    @Test func theFollowUpOnlySleepsAndNeverForces() {
        let script = PowerCommands.shutdownFallbackScript
        #expect(!script.contains("sudo"))
        #expect(!script.contains("shutdown"))
        #expect(script.contains("HIDIdleTime"))
        #expect(script.contains("/usr/bin/pmset sleepnow"))
        #expect(script.contains("/usr/bin/open -g \"$2\""))
        #expect(!script.contains("trap"), "a real shutdown must be able to kill it")

        let command = PowerCommands.shutdownFallback(delay: 90, appPath: "/A.app", logPath: "/l.log")
        #expect(command.executable == "/bin/sh")
        #expect(Array(command.arguments.dropFirst(2)) == ["lasttrack-shutdown-fallback", "90", "/A.app", "/l.log"])
        #expect(command.arguments[1] == script, "parameters are positional, never spliced into the script")
    }

    // MARK: Dry run

    @Test(arguments: [PrivilegeStatus.installed, .missing])
    func dryRunOnlyLogsEveryTierAndSpawnsNothing(_ privilege: PrivilegeStatus) async {
        let log = MemoryEventLog()
        let power = DryRunPowerController(log: log, privilege: privilege)
        let executor = DryRunShutdownExecutor(power: power, log: log, appPath: "/A.app", logPath: "/l.log")

        let results = await executor.execute(cancellation: ShutdownCancellation())

        #expect(results.map(\.tier) == [.resetSleepDisabled, .fallbackHelper, .appleEvent, .sleepNow])
        #expect(results.allSatisfy { $0.outcome == .loggedOnly })
        #expect(results.delegatedHelperPID == nil)
        #expect(log.lines.allSatisfy { $0.hasPrefix("dry-run: ") })
        #expect(!log.lines.contains { $0.contains("/sbin/shutdown") })
        #expect(log.lines.first == "dry-run: shutdown tier resetSleepDisabled")
        #expect(log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"))
        #expect(log.lines.contains { $0.contains("lasttrack-shutdown-fallback 90 /A.app /l.log") })
        #expect(log.lines.last == "dry-run: shutdown tier sleepNow (if the event cannot be sent): /usr/bin/pmset sleepnow")
    }

    @Test func dryRunCancelledLogsNoSleep() async {
        let log = MemoryEventLog()
        let cancellation = ShutdownCancellation()
        cancellation.cancel()
        let executor = DryRunShutdownExecutor(power: DryRunPowerController(log: log), log: log)

        let results = await executor.execute(cancellation: cancellation)

        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent])
        #expect(!log.lines.contains { $0.contains("sleepnow") })
    }

    @Test func dryRunFactoryNeverHandsARealControllerToTheShutdown() async throws {
        let rig = try ControllerRig(sleepDisabled: true)
        try rig.createFlag()
        let log = MemoryEventLog()

        let executor = PowerModule.shutdownExecutor(dryRun: true, power: rig.controller, log: log)
        _ = await executor.execute(cancellation: ShutdownCancellation())

        #expect(executor is DryRunShutdownExecutor)
        #expect(rig.runner.commands.isEmpty)
        #expect(rig.runner.spawned.isEmpty)
        #expect(rig.flagExists)
        #expect(log.lines.allSatisfy { $0.hasPrefix("dry-run: ") })
    }

    @Test func factoryPicksImplementations() throws {
        let paths = try temporaryPaths()
        let log = MemoryEventLog()
        #expect(PowerModule.controller(dryRun: true, paths: paths, log: log) is DryRunPowerController)
        #expect(PowerModule.controller(dryRun: false, paths: paths, log: log) is SystemPowerController)
        let dry = PowerModule.controller(dryRun: true, paths: paths, log: log)
        #expect(PowerModule.shutdownExecutor(dryRun: false, power: dry, log: log) is SystemShutdownExecutor)
        #expect(log.lines.isEmpty, "building implementations runs nothing")
    }
}
