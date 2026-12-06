import AgentWakeCore
import AgentWakePower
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
