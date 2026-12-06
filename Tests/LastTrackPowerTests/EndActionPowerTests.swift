import LastTrackCore
import LastTrackPower
import Foundation
import Testing

// The system side of the end action sleep, the display hold and the lock on lid close. Every real
// implementation is driven through injected fakes: no test sleeps the Mac, holds the display or
// locks the screen.

// MARK: - End action sleep

@Suite struct EndActionSleepExecution {
    @Test func theRealExecutorRunsOnlyPmsetSleepnow() async {
        let runner = RecordingRunner()
        let log = MemoryEventLog()
        let result = await SystemSleepExecutor(log: log, runner: runner).sleepNow()
        #expect(runner.commands == [ExternalCommand("/usr/bin/pmset", ["sleepnow"])])
        #expect(runner.spawned.isEmpty)
        #expect(result == ShutdownTierResult(tier: .sleepNow, outcome: .performed))
        #expect(log.lines == ["end action sleep: /usr/bin/pmset sleepnow"])
    }

    @Test func aFailureOrATimeoutIsReportedNotRetried() async {
        let failing = RecordingRunner(results: [PowerCommands.sleepNow: CommandResult(status: 1)])
        let failed = await SystemSleepExecutor(log: MemoryEventLog(), runner: failing).sleepNow()
        #expect(failed.outcome == .failed("exit 1"))
        #expect(failing.commands.count == 1)

        let hung = RecordingRunner(results: [PowerCommands.sleepNow: .timeout])
        let timedOut = await SystemSleepExecutor(log: MemoryEventLog(), runner: hung).sleepNow()
        #expect(timedOut.outcome == .failed("timed out"))
    }

    @Test func theDryRunOnlyLogs() async {
        let log = MemoryEventLog()
        let result = await DryRunSystemSleep(log: log).sleepNow()
        #expect(result.outcome == .loggedOnly)
        #expect(log.lines == ["dry-run: end action sleep: /usr/bin/pmset sleepnow"])
    }

    @Test func theFactoryPicksTheDryRunTwin() {
        let log = MemoryEventLog()
        #expect(PowerModule.sleeper(dryRun: true, log: log) is DryRunSystemSleep)
        #expect(PowerModule.sleeper(dryRun: false, log: log) is SystemSleepExecutor)
        #expect(log.lines.isEmpty, "making one runs nothing")
    }

    @Test func noSudoAndNoAppleEventIsInvolved() {
        #expect(PowerCommands.sleepNow.argv == ["/usr/bin/pmset", "sleepnow"])
        #expect(!PowerCommands.sleepNow.argv.contains(PowerCommands.sudo))
    }
}

// MARK: - Display hold

private final class FailingAssertions: IdleAssertionCreating {
    func create(name: String) -> Result<UInt32, IdleAssertionError> { .failure(IdleAssertionError(code: -536_870_212)) }
    func release(_ id: UInt32) {}
}

@Suite struct DisplayHoldExecution {
    @Test func oneAssertionCreatedOnHoldAndReleasedOnRelease() throws {
        let assertions = FakeAssertions()
        let hold = SystemDisplayHold(log: MemoryEventLog(), assertions: assertions)
        try hold.setDisplayHold(true)
        try hold.setDisplayHold(true)
        #expect(assertions.created == [SystemDisplayHold.assertionName])
        #expect(hold.isHeld)
        try hold.setDisplayHold(false)
        try hold.setDisplayHold(false)
        #expect(assertions.released == [77])
        #expect(!hold.isHeld)
    }

    @Test func aRefusedAssertionThrowsAndHoldsNothing() {
        let hold = SystemDisplayHold(log: MemoryEventLog(), assertions: FailingAssertions())
        #expect(throws: PowerControlError.self) { try hold.setDisplayHold(true) }
        #expect(!hold.isHeld)
    }

    @Test func theAssertionNamesTheAppNotAPerson() {
        #expect(SystemDisplayHold.assertionName.hasPrefix(LastTrackVersion.appName))
    }

    @Test func theDryRunOnlyLogs() throws {
        let log = MemoryEventLog()
        let hold = PowerModule.displayHold(dryRun: true, log: log)
        try hold.setDisplayHold(true)
        try hold.setDisplayHold(false)
        #expect(log.lines == [
            "dry-run: display assertion PreventUserIdleDisplaySleep hold",
            "dry-run: display assertion PreventUserIdleDisplaySleep release",
        ])
        #expect(PowerModule.displayHold(dryRun: false, log: log) is SystemDisplayHold)
    }
}

// MARK: - Screen lock

private struct FakeResolver: ScreenLockResolving {
    /// Nil: the call cannot be resolved. Otherwise what it returns.
    let status: Int32?
    let calls: Locked<Int>

    init(status: Int32?) {
        self.status = status
        calls = Locked(0)
    }

    func immediateLock() -> (@Sendable () -> Int32)? {
        guard let status else { return nil }
        let calls = calls
        return {
            calls.withLock { $0 += 1 }
            return status
        }
    }
}

private struct FakePreferences: PreferenceReading {
    var values: [String: Int]
    func integer(_ key: String, domain: String) -> Int? {
        domain == SystemScreenLocker.screenSaverDomain ? values[key] : nil
    }
}

@Suite struct ScreenLockExecution {
    @Test func theImmediateLockIsUsedWhenItResolves() {
        let resolver = FakeResolver(status: 0)
        let runner = RecordingRunner()
        let locker = SystemScreenLocker(log: MemoryEventLog(), resolver: resolver, runner: runner, preferences: FakePreferences(values: [:]))
        #expect(locker.lockScreen() == .locked)
        #expect(resolver.calls.withLock { $0 } == 1)
        #expect(runner.commands.isEmpty)
    }

    @Test func withoutItTheDisplaySleepsInstead() {
        let runner = RecordingRunner()
        let locker = SystemScreenLocker(
            log: MemoryEventLog(), resolver: FakeResolver(status: nil), runner: runner, preferences: FakePreferences(values: [:]))
        #expect(locker.lockScreen() == .displaySlept)
        #expect(runner.commands == [ExternalCommand("/usr/bin/pmset", ["displaysleepnow"])])
    }

    @Test func aFailedLockAlsoFallsBackToTheDisplay() {
        let runner = RecordingRunner()
        let locker = SystemScreenLocker(
            log: MemoryEventLog(), resolver: FakeResolver(status: -1), runner: runner, preferences: FakePreferences(values: [:]))
        #expect(locker.lockScreen() == .displaySlept)
        #expect(runner.commands == [PowerCommands.displaySleepNow])
    }

    @Test func aFailedFallbackIsReported() {
        let runner = RecordingRunner(results: [PowerCommands.displaySleepNow: CommandResult(status: 2)])
        let locker = SystemScreenLocker(
            log: MemoryEventLog(), resolver: FakeResolver(status: nil), runner: runner, preferences: FakePreferences(values: [:]))
        #expect(locker.lockScreen() == .failed("exit 2"))
    }

    @Test(arguments: [
        (nil, nil, nil), (0, nil, false), (0, 5, false), (1, 0, true), (1, 5, false), (1, nil, nil),
    ] as [(Int?, Int?, Bool?)])
    func whetherThePasswordIsAskedAtOnce(ask: Int?, delay: Int?, expected: Bool?) {
        var values: [String: Int] = [:]
        values[SystemScreenLocker.askForPasswordKey] = ask
        values[SystemScreenLocker.askForPasswordDelayKey] = delay
        let preferences = FakePreferences(values: values)
        let locker = SystemScreenLocker(
            log: MemoryEventLog(), resolver: FakeResolver(status: nil), runner: RecordingRunner(), preferences: preferences)
        #expect(locker.passwordRequiredImmediately() == expected)
        #expect(DryRunScreenLocker(log: MemoryEventLog(), preferences: preferences).passwordRequiredImmediately() == expected)
    }

    @Test func theDryRunLocksNothing() {
        let log = MemoryEventLog()
        let locker = PowerModule.screenLocker(dryRun: true, log: log)
        #expect(locker.lockScreen() == .loggedOnly)
        #expect(log.lines == ["dry-run: lock the screen (login framework immediate lock, else /usr/bin/pmset displaysleepnow)"])
        #expect(PowerModule.screenLocker(dryRun: false, log: log) is SystemScreenLocker)
    }

    @Test func theLockEntryPointIsNamedInOnePlace() {
        #expect(LoginFrameworkLock.frameworkPath.hasPrefix("/System/Library/PrivateFrameworks/"))
        #expect(LoginFrameworkLock.symbol == "SACLockScreenImmediate")
    }
}

// MARK: - External display reading

private struct DisplayProbe: PowerProbing {
    var external: Bool?
    func sleepDisabled() -> Bool? { false }
    func lidClosed() -> Bool? { true }
    func battery() -> BatteryReading? { nil }
    func thermal() -> ThermalLevel { .nominal }
    func externalDisplayConnected() -> Bool? { external }
}

@Suite struct ExternalDisplayReading {
    @Test func theReadingCarriesTheProbeAnswerAndUnknownIsNone() {
        #expect(DisplayProbe(external: true).readings().externalDisplayConnected)
        #expect(!DisplayProbe(external: false).readings().externalDisplayConnected)
        #expect(!DisplayProbe(external: nil).readings().externalDisplayConnected, "unknown: the lock stays possible")
        #expect(!FakeProbe().readings().externalDisplayConnected, "a probe that does not say")
    }

    /// Read-only: the online display list, no privilege. Its value depends on the Mac.
    @Test func theLiveProbeAnswers() {
        _ = IOKitPowerProbe().externalDisplayConnected()
    }
}
