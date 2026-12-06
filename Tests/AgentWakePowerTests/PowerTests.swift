import AgentWakeCore
import AgentWakePower
import Foundation
import Testing

@Test func dryRunSleepDisabledWriteOnlyLogs() throws {
    let log = MemoryEventLog()
    let power = DryRunPowerController(log: log)

    let write = try power.setSleepDisabled(true)

    #expect(write.dryRun)
    #expect(!write.isMismatch)
    #expect(power.readings().sleepDisabled)
    #expect(log.lines.allSatisfy { $0.hasPrefix("dry-run: ") })
    #expect(!log.lines.isEmpty)
}

@Test func dryRunEverySeamLogsTheCommandItStandsFor() throws {
    let log = MemoryEventLog()
    let power = DryRunPowerController(log: log, privilege: .missing)

    _ = try power.setSleepDisabled(true)
    _ = try power.setSleepDisabled(false)
    try power.setIdleAssertion(true)
    try power.reconcileAtLaunch(wantSleepDisabled: false)
    try power.installPrivilegeRule()
    try power.removePrivilegeRule()

    #expect(log.lines == [
        "dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1",
        "dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0",
        "dry-run: idle assertion PreventUserIdleSystemSleep hold",
        "dry-run: reconcile at launch, want SleepDisabled 0",
        "dry-run: install /etc/sudoers.d/agentwake through the administrator prompt",
        "dry-run: remove /etc/sudoers.d/agentwake through the administrator prompt",
    ])
    #expect(power.idleAssertionHeld)
    #expect(power.privilegeStatus() == .missing)
}

@Test func dryRunReaderGivesLiveReadingsButTheRequestedSleepDisabled() throws {
    let probe = FakeProbe(.init(sleepDisabled: false, lidClosed: true, battery: BatteryReading(onBattery: true, percent: 30), thermal: .fair))
    let power = DryRunPowerController(log: MemoryEventLog(), reader: ProbePowerReader(probe: probe, privilege: .installed))

    _ = try power.setSleepDisabled(true)

    #expect(power.readings() == PowerReadings(onBattery: true, batteryPercent: 30, thermal: .fair, lidClosed: true, sleepDisabled: true))
    #expect(power.privilegeStatus() == .installed)
}

/// A probe with a fixed battery answer and a fixed presence answer.
private struct BatteryProbe: PowerProbing {
    var reading: BatteryReading?
    var present: Bool
    func sleepDisabled() -> Bool? { false }
    func lidClosed() -> Bool? { false }
    func battery() -> BatteryReading? { reading }
    func thermal() -> ThermalLevel { .nominal }
    func batteryPresent() -> Bool { present }
}

@Test func anUnreadableBatteryIsReportedOnlyWhenOneExists() {
    // A laptop whose source cannot be read, or whose charge is missing.
    #expect(BatteryProbe(reading: nil, present: true).readings().batteryUnreadable)
    #expect(BatteryProbe(reading: BatteryReading(onBattery: false, percent: nil), present: true).readings().batteryUnreadable)
    // On battery without a charge, whatever the presence check says.
    #expect(BatteryProbe(reading: BatteryReading(onBattery: true, percent: nil), present: false).readings().batteryUnreadable)
    // Readable, or a desktop: false.
    #expect(!BatteryProbe(reading: BatteryReading(onBattery: true, percent: 40), present: true).readings().batteryUnreadable)
    #expect(!BatteryProbe(reading: nil, present: false).readings().batteryUnreadable)
    #expect(!BatteryProbe(reading: BatteryReading(onBattery: false, percent: nil), present: false).readings().batteryUnreadable)
    #expect(!FakeProbe().readings().batteryUnreadable, "a probe that does not say is a desktop")
}

/// Read-only IOKit, IOPS and thermal probes on this Mac. Opt-in so the suite stays machine-independent:
/// `AGENTWAKE_LIVE_PROBE=1 swift test --filter liveProbe`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AGENTWAKE_LIVE_PROBE"] == "1"))
func liveProbe() {
    let probe = IOKitPowerProbe()
    let line = "live probe: SleepDisabled=\(String(describing: probe.sleepDisabled())) "
        + "AppleClamshellState=\(String(describing: probe.lidClosed())) "
        + "battery=\(String(describing: probe.battery())) thermal=\(probe.thermal().rawValue) "
        + "readings=\(probe.readings())"
    print(line)
    #expect(probe.sleepDisabled() != nil)
    #expect(probe.lidClosed() != nil)
}

@Suite struct ProcessTableTests {
    @Test func recognisesThisProcessByNameAndStartTime() throws {
        let pid = getpid()
        let arguments = try #require(ProcessTable.arguments(pid: pid))
        let start = try #require(ProcessTable.startTime(pid: pid))
        let name = try #require(arguments.first)
        #expect(ProcessTable.isRunning(pid: pid, named: name, startTime: start))
        #expect(!ProcessTable.isRunning(pid: pid, named: name, startTime: start - 10), "another start time is another process")
        #expect(!ProcessTable.isRunning(pid: pid, named: "agentwake-shutdown-fallback"))
        #expect(!SystemHelperProcesses().terminate(HelperProcess(pid: pid, startTime: start), named: "agentwake-shutdown-fallback"))
    }
}
