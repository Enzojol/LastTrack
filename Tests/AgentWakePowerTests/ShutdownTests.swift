import AgentWakeCore
import AgentWakePower
import Foundation
import Testing

/// Cancels the running task from inside the wait, as quitting the app mid-shutdown would.
final class CancellingPauser: ShutdownPausing {
    func pause(seconds: TimeInterval) async {
        withUnsafeCurrentTask { $0?.cancel() }
    }
}

@Suite struct ShutdownTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    private func executor(
        privilege: PrivilegeStatus, results: [ExternalCommand: CommandResult] = [:], eventFailure: AppleEventSendError? = nil,
        pauser: (any ShutdownPausing)? = nil
    ) -> (SystemShutdownExecutor, RecordingRunner, FakeAppleEvents, DryRunPowerController, ManualWallClock) {
        let clock = ManualWallClock(start)
        let log = MemoryEventLog()
        let power = DryRunPowerController(log: log, base: PowerReadings(onBattery: false, batteryPercent: nil, thermal: .nominal, lidClosed: false, sleepDisabled: true), privilege: privilege)
        let runner = RecordingRunner(clock: clock, results: results)
        let events = FakeAppleEvents(clock: clock, failure: eventFailure)
        let executor = SystemShutdownExecutor(
            power: power, log: log, fallbackDelay: 90, runner: runner, appleEvents: events,
            pauser: pauser ?? FakePauser(clock: clock)
        )
        return (executor, runner, events, power, clock)
    }

    @Test func tiersRunInOrderWithTheForcedTierNinetySecondsLater() async {
        let (executor, runner, events, power, _) = executor(privilege: .installed)

        let results = await executor.execute()

        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .sudoShutdown, .sleepNow])
        #expect(results[0].outcome == .performed)
        #expect(results[1].outcome == .performed)
        #expect(results[2].outcome == .performed)
        #expect(results[3].outcome == .skipped("sudo shutdown accepted"))
        #expect(!power.readings().sleepDisabled, "SleepDisabled reset before anything else")
        #expect(events.sentAt == [start])
        #expect(runner.calls == [RecordingRunner.Call(at: start + 90, command: PowerCommands.sudoShutdown)])
    }

    @Test func withoutTheRuleTheFallbackIsSleepNow() async {
        let (executor, runner, _, _, _) = executor(privilege: .missing)

        let results = await executor.execute()

        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .sudoShutdown, .sleepNow])
        #expect(results[2].outcome == .skipped("sudoers rule missing"))
        #expect(results[3].outcome == .performed)
        #expect(runner.calls == [RecordingRunner.Call(at: start + 90, command: PowerCommands.sleepNow)])
    }

    @Test func aRefusedSudoShutdownFallsBackToSleepNow() async {
        let (executor, runner, _, _, _) = executor(privilege: .installed, results: [PowerCommands.sudoShutdown: sudoRefusal])

        let results = await executor.execute()

        #expect(results[2].outcome == .failed("exit 1"))
        #expect(results[3].outcome == .performed)
        #expect(runner.commands == [PowerCommands.sudoShutdown, PowerCommands.sleepNow])
    }

    @Test func aTimedOutSudoShutdownIsNeverRetried() async {
        let (executor, runner, _, _, _) = executor(privilege: .installed, results: [PowerCommands.sudoShutdown: .timeout])
        let results = await executor.execute()
        #expect(runner.commands == [PowerCommands.sudoShutdown])
        #expect(results.last?.outcome == .skipped("sudo shutdown timed out"))
    }

    @Test func aFailedAppleEventGoesStraightToTheForcedTier() async {
        let (executor, runner, events, _, _) = executor(privilege: .installed, eventFailure: AppleEventSendError(code: -1743))

        let results = await executor.execute()

        #expect(results[1].outcome == .failed("AppleEventSendError(code: -1743)"))
        #expect(events.sentAt == [start])
        #expect(runner.calls == [RecordingRunner.Call(at: start, command: PowerCommands.sudoShutdown)])
    }

    @Test func cancellingDuringTheWaitNeverForces() async {
        let (executor, runner, _, _, _) = executor(privilege: .installed, pauser: CancellingPauser())

        let results = await Task { await executor.execute() }.value

        #expect(runner.commands.isEmpty)
        #expect(results.suffix(2).map(\.outcome) == [.skipped("cancelled"), .skipped("cancelled")])
    }

    @Test func permissionProbeIsDelegated() {
        let (executor, _, _, _, _) = executor(privilege: .installed)
        #expect(executor.appleEventPermission() == .granted)
    }

    // MARK: Dry run

    @Test(arguments: [PrivilegeStatus.installed, .missing])
    func dryRunOnlyLogsEveryTier(_ privilege: PrivilegeStatus) async {
        let log = MemoryEventLog()
        let power = DryRunPowerController(log: log, privilege: privilege)
        let executor = DryRunShutdownExecutor(power: power, log: log)

        let results = await executor.execute()

        #expect(results.map(\.tier) == [.resetSleepDisabled, .appleEvent, .sudoShutdown, .sleepNow])
        #expect(results[0].outcome == .loggedOnly)
        #expect(results[1].outcome == .loggedOnly)
        let forced = privilege == .installed ? results[2] : results[3]
        #expect(forced.outcome == .loggedOnly)
        #expect(log.lines.allSatisfy { $0.hasPrefix("dry-run: ") })
        #expect(log.lines.first == "dry-run: shutdown tier resetSleepDisabled")
        #expect(log.lines.contains("dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"))
        let expectedLast = privilege == .installed
            ? "dry-run: shutdown tier sudoShutdown: /usr/bin/sudo -n /sbin/shutdown -h now"
            : "dry-run: shutdown tier sleepNow: /usr/bin/pmset sleepnow"
        #expect(log.lines.last == expectedLast)
    }

    @Test func dryRunFactoryNeverHandsARealControllerToTheShutdown() async throws {
        let rig = try ControllerRig(sleepDisabled: true)
        try rig.createFlag()
        let log = MemoryEventLog()

        let executor = PowerModule.shutdownExecutor(dryRun: true, power: rig.controller, log: log)
        _ = await executor.execute()

        #expect(executor is DryRunShutdownExecutor)
        #expect(rig.runner.commands.isEmpty)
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
