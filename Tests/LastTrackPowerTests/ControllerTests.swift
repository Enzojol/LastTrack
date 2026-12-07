import LastTrackCore
import LastTrackPower
import Foundation
import Testing

/// Lets a fake's callback reach a runner created after it.
final class RunnerBox: @unchecked Sendable {
    var runner: RecordingRunner?
}

@Suite struct ControllerTests {
    @Test func acquireWritesFlagAndWatchdogThenPmsetAndReadsBack() throws {
        let rig = try ControllerRig()

        let write = try rig.controller.setSleepDisabled(true)

        #expect(write == SleepDisabledWrite(requested: true, actual: true, dryRun: false))
        #expect(rig.runner.commands == [PowerCommands.setSleepDisabled(true)])
        let flag = try #require(rig.controller.ownedFlag)
        #expect(flag.lastPathComponent.hasPrefix("sleep-disabled-owned."))
        #expect(rig.runner.spawned == [
            PowerCommands.watchdog(appPID: 999, ownershipFlag: flag, heartbeat: rig.paths.sleepDisabledHeartbeat),
        ])
        let heartbeat = try FileManager.default.attributesOfItem(atPath: rig.paths.sleepDisabledHeartbeat.path(percentEncoded: false))
        let touched = try #require(heartbeat[.modificationDate] as? Date)
        #expect(touched.timeIntervalSinceNow > -60, "touched before the watchdog starts")
        #expect(rig.flagExists)
        #expect(rig.controller.watchdogPID == 4242)
        #expect(try String(contentsOf: flag, encoding: .utf8) == "app=999 watchdog=4242\n")
    }

    @Test func secondAcquireReusesTheLiveWatchdog() throws {
        let rig = try ControllerRig()
        _ = try rig.controller.setSleepDisabled(true)
        _ = try rig.controller.setSleepDisabled(true)
        #expect(rig.runner.spawned.count == 1)
    }

    @Test func aOneWeDidNotSetIsNeitherTakenOverNorReset() throws {
        let rig = try ControllerRig(sleepDisabled: true)

        let acquired = try rig.controller.setSleepDisabled(true)
        let released = try rig.controller.setSleepDisabled(false)

        #expect(acquired.actual)
        #expect(released.actual && released.isMismatch)
        #expect(rig.runner.commands.isEmpty)
        #expect(rig.runner.spawned.isEmpty)
        #expect(!rig.flagExists)
    }

    @Test func sudoRefusalMapsToPermissionMissingAndUndoesFlagAndWatchdog() throws {
        let rig = try ControllerRig(results: [PowerCommands.setSleepDisabled(true): sudoRefusal])

        #expect(throws: PowerControlError.permissionMissing) { try rig.controller.setSleepDisabled(true) }
        #expect(!rig.flagExists)
        #expect(rig.runner.terminated == [4242])
        #expect(rig.controller.watchdogPID == nil)
    }

    @Test func pmsetFailureIsCommandFailed() throws {
        let rig = try ControllerRig(results: [PowerCommands.setSleepDisabled(true): CommandResult(status: 2, stderr: "pmset: bad")])
        #expect(throws: PowerControlError.commandFailed(command: "/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1", status: 2)) {
            try rig.controller.setSleepDisabled(true)
        }
    }

    @Test func aRepeatingFailureIsLoggedOnceWithItsWatchdogLines() throws {
        let rig = try ControllerRig(results: [PowerCommands.setSleepDisabled(true): CommandResult(status: 2, stderr: "pmset: bad")])
        for _ in 0..<3 { _ = try? rig.controller.setSleepDisabled(true) }
        #expect(rig.log.lines.filter { $0.hasPrefix("command failed") }.count == 1)
        #expect(rig.log.lines.filter { $0.hasPrefix("watchdog started") }.count == 1)
        #expect(rig.log.lines.filter { $0.hasPrefix("watchdog stopped") }.count == 1)
        #expect(!rig.flagExists)
        #expect(rig.controller.watchdogPID == nil, "every failed attempt still stops its watchdog")
    }

    @Test func aFailedReacquireKeepsTheWatchdogOfAHoldThatIsStillOurs() throws {
        let rig = try ControllerRig(followWrites: false)
        _ = try rig.controller.setSleepDisabled(true)
        rig.probe.setSleepDisabled(true)
        let flag = try #require(rig.controller.ownedFlag)
        // The release does not take: SleepDisabled still reads 1, the flag and watchdog stay.
        let release = try rig.controller.setSleepDisabled(false)
        #expect(release.isMismatch)
        #expect(rig.controller.watchdogPID == 4242)

        rig.runner.answer(PowerCommands.setSleepDisabled(true), with: CommandResult(status: 2, stderr: "pmset: bad"))
        #expect(throws: PowerControlError.self) { try rig.controller.setSleepDisabled(true) }

        #expect(rig.runner.terminated.isEmpty, "the 1 is still ours: its watchdog keeps guarding it")
        #expect(rig.controller.watchdogPID == 4242)
        #expect(rig.controller.ownedFlag == flag)
        #expect(FileManager.default.fileExists(atPath: flag.path(percentEncoded: false)))
    }

    @Test func releaseWhenOwnedWritesZeroClearsFlagAndStopsWatchdog() throws {
        let rig = try ControllerRig()
        _ = try rig.controller.setSleepDisabled(true)

        let write = try rig.controller.setSleepDisabled(false)

        #expect(write == SleepDisabledWrite(requested: false, actual: false, dryRun: false))
        #expect(rig.runner.commands == [PowerCommands.setSleepDisabled(true), PowerCommands.setSleepDisabled(false)])
        #expect(!rig.flagExists)
        #expect(rig.runner.terminated == [4242])
    }

    @Test func readBackMismatchIsReportedAndOwnershipKept() throws {
        let rig = try ControllerRig(followWrites: false)
        let write = try rig.controller.setSleepDisabled(true)
        #expect(write.isMismatch)
        #expect(rig.flagExists, "still ours: a later release must be allowed to reset it")
        #expect(rig.log.lines.contains("SleepDisabled mismatch: asked 1, reads 0"))
    }

    // MARK: Quit during a write

    @Test func quittingDuringAnAcquireWaitsForItAndEndsAtZero() throws {
        let rig = try ControllerRig(gate: PowerCommands.setSleepDisabled(true))
        let controller = rig.controller
        let acquireDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = try? controller.setSleepDisabled(true)
            acquireDone.signal()
        }
        rig.runner.gateEntered.wait()

        let quitDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            try? controller.releaseForQuit()
            quitDone.signal()
        }
        #expect(quitDone.wait(timeout: .now() + 0.2) == .timedOut, "the quit waits for the acquire in flight")
        rig.runner.gateRelease.signal()
        acquireDone.wait()
        quitDone.wait()

        #expect(rig.probe.sleepDisabled() == false)
        #expect(!rig.flagExists)
        #expect(rig.runner.commands.last == PowerCommands.setSleepDisabled(false).withTimeout(PowerCommands.quitTimeout))
    }

    @Test func anAcquireAfterTheQuitIsRefusedWithoutTouchingAnything() throws {
        let rig = try ControllerRig()
        try rig.controller.releaseForQuit()

        let write = try rig.controller.setSleepDisabled(true)

        #expect(!write.actual)
        #expect(rig.runner.commands.isEmpty)
        #expect(rig.runner.spawned.isEmpty)
        #expect(!rig.flagExists)
        #expect(rig.probe.sleepDisabled() == false)
    }

    @Test func theQuitKeepsTheFlagUntilTheFinalReadShowsZero() throws {
        let rig = try ControllerRig(followWrites: false)
        try rig.createFlag()
        rig.probe.setSleepDisabled(true)

        try rig.controller.releaseForQuit()

        #expect(rig.flagExists, "still reads 1: the watchdog or a later launch must still reset it")
        rig.probe.setSleepDisabled(false)
        try rig.controller.releaseForQuit()
        #expect(!rig.flagExists)
    }

    @Test func quittingWithNothingOwnedRunsNothing() throws {
        let rig = try ControllerRig()
        try rig.controller.releaseForQuit()
        #expect(rig.runner.commands.isEmpty)
    }

    // MARK: Leftovers of a previous run

    @Test func aLeftoverWatchdogIsStoppedBeforeTheLaunchResetAndCannotUndoTheNewHold() throws {
        let commandsAtSignal = Locked<[Int]>([])
        let box = RunnerBox()
        let helpers = LeftoverHelpers(running: [5555: PowerCommands.watchdogProcessName]) { _ in
            let count = box.runner?.commands.count ?? -1
            commandsAtSignal.withLock { $0.append(count) }
        }
        let rig = try ControllerRig(sleepDisabled: true, helpers: helpers)
        box.runner = rig.runner
        let oldFlag = try rig.createFlag(watchdogPID: 5555)

        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)

        #expect(helpers.terminated == [5555])
        #expect(commandsAtSignal.withLock { $0 } == [0], "SIGTERM before any write")
        #expect(rig.runner.commands == [PowerCommands.setSleepDisabled(false)])
        #expect(!FileManager.default.fileExists(atPath: oldFlag.path(percentEncoded: false)))

        _ = try rig.controller.setSleepDisabled(true)
        let newFlag = try #require(rig.controller.ownedFlag)
        #expect(newFlag != oldFlag)

        // Had the old watchdog survived, its script tests and removes only its own file.
        if FileManager.default.fileExists(atPath: oldFlag.path(percentEncoded: false)) {
            rig.probe.setSleepDisabled(false)
            try? FileManager.default.removeItem(at: oldFlag)
        }
        #expect(rig.probe.sleepDisabled() == true)
        #expect(FileManager.default.fileExists(atPath: newFlag.path(percentEncoded: false)))
    }

    @Test func aLegacyFlagIsMigratedAtLaunch() throws {
        let rig = try ControllerRig(sleepDisabled: false)
        try rig.createFlag()
        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)
        #expect(!rig.flagExists)
        _ = try rig.controller.setSleepDisabled(true)
        #expect(rig.paths.existingOwnershipFlags() == [try #require(rig.controller.ownedFlag)])
    }

    @Test func aDeadOrForeignPidInALeftoverFlagIsNeverSignalled() throws {
        let helpers = LeftoverHelpers(running: [5555: "something-else"])
        let rig = try ControllerRig(sleepDisabled: true, helpers: helpers)
        try rig.createFlag(watchdogPID: 5555)
        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)
        #expect(helpers.terminated.isEmpty)
        #expect(!rig.flagExists)
    }

    // MARK: Launch-time reset rule

    @Test func launchResetsAnOwnedOneThatIsNotWanted() throws {
        let rig = try ControllerRig(sleepDisabled: true)
        try rig.createFlag()

        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)

        #expect(rig.runner.commands == [PowerCommands.setSleepDisabled(false)])
        #expect(!rig.flagExists)
    }

    @Test func launchKeepsAnOwnedOneThatIsWanted() throws {
        let rig = try ControllerRig(sleepDisabled: true)
        try rig.createFlag()
        try rig.controller.reconcileAtLaunch(wantSleepDisabled: true)
        #expect(rig.runner.commands.isEmpty)
        #expect(rig.flagExists)
    }

    @Test func launchNeverResetsAOneWithoutTheFlag() throws {
        let rig = try ControllerRig(sleepDisabled: true)
        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)
        #expect(rig.runner.commands.isEmpty)
    }

    @Test func launchDropsAStaleFlagWhenAlreadyZero() throws {
        let rig = try ControllerRig(sleepDisabled: false)
        try rig.createFlag()
        try rig.controller.reconcileAtLaunch(wantSleepDisabled: false)
        #expect(rig.runner.commands.isEmpty)
        #expect(!rig.flagExists)
    }

    @Test func launchResetWithoutPermissionThrowsAndKeepsTheFlag() throws {
        let rig = try ControllerRig(sleepDisabled: true, results: [PowerCommands.setSleepDisabled(false): sudoRefusal])
        try rig.createFlag()
        #expect(throws: PowerControlError.permissionMissing) { try rig.controller.reconcileAtLaunch(wantSleepDisabled: false) }
        #expect(rig.flagExists)
    }

    // MARK: Privilege

    @Test func privilegeStatusComesFromSudoList() throws {
        let installed = try ControllerRig()
        #expect(installed.controller.privilegeStatus() == .installed)
        #expect(installed.runner.commands == [PowerCommands.privilegeCheck])

        let missing = try ControllerRig(results: [PowerCommands.privilegeCheck: sudoRefusal])
        #expect(missing.controller.privilegeStatus() == .missing)
    }

    @Test func theRuleOfAnEarlierVersionIsToldApartFromAWiderGrant() throws {
        // The earlier rule: `-h now` listed, `-r now` refused.
        let older = try ControllerRig(results: [PowerCommands.widerShutdownCheck: sudoRefusal])
        #expect(older.controller.olderRuleGrantsShutdown())
        #expect(older.runner.commands == [PowerCommands.olderRuleCheck, PowerCommands.widerShutdownCheck])

        // The current rule: neither listed.
        let current = try ControllerRig(results: [
            PowerCommands.olderRuleCheck: sudoRefusal, PowerCommands.widerShutdownCheck: sudoRefusal,
        ])
        #expect(!current.controller.olderRuleGrantsShutdown())
        #expect(current.runner.commands == [PowerCommands.olderRuleCheck])

        // A wider grant covers both: reinstalling would not change it.
        let wider = try ControllerRig()
        #expect(!wider.controller.olderRuleGrantsShutdown())

        let hung = try ControllerRig(results: [PowerCommands.olderRuleCheck: .timeout])
        #expect(!hung.controller.olderRuleGrantsShutdown())
        let hungWider = try ControllerRig(results: [PowerCommands.widerShutdownCheck: .timeout])
        #expect(!hungWider.controller.olderRuleGrantsShutdown())
    }

    @Test func aTimedOutPrivilegeProbeIsUnknownNotMissing() throws {
        let rig = try ControllerRig(results: [PowerCommands.privilegeCheck: .timeout])
        #expect(rig.controller.privilegeStatus() == .unknown)
    }

    @Test func aTimedOutWriteIsDecidedByTheReadBack() throws {
        // The write hung but did not apply: reported as a mismatch, never assumed applied.
        let notApplied = try ControllerRig(results: [PowerCommands.setSleepDisabled(true): .timeout])
        let write = try notApplied.controller.setSleepDisabled(true)
        #expect(!write.actual && write.isMismatch)
        #expect(notApplied.flagExists, "kept so a later release may still reset it")

        // The release hung but the value reads 0: done, flag removed.
        let applied = try ControllerRig(results: [PowerCommands.setSleepDisabled(false): .timeout])
        _ = try applied.controller.setSleepDisabled(true)
        applied.probe.setSleepDisabled(false)
        let release = try applied.controller.setSleepDisabled(false)
        #expect(!release.actual && !release.isMismatch)
        #expect(!applied.flagExists)
    }

    @Test func installRunsOneAdministratorPromptThenChecks() throws {
        let rig = try ControllerRig()
        try rig.controller.installPrivilegeRule()
        let prompt = PowerCommands.administratorPrompt(shellScript: try SudoersRule.installScript(for: "alice", home: "/Users/alice"), prompt: PrivilegePromptWording.install)
        #expect(rig.runner.commands == [prompt, PowerCommands.privilegeCheck])
    }

    @Test func installRefusesAHostileUserNameBeforeAnyCommand() throws {
        let rig = try ControllerRig(userName: "x ALL=(ALL) NOPASSWD: ALL")
        #expect(throws: PowerControlError.invalidUserName("x ALL=(ALL) NOPASSWD: ALL")) { try rig.controller.installPrivilegeRule() }
        #expect(rig.runner.commands.isEmpty)
    }

    @Test func installWritesTheNameAndTheHomeTheEnvironmentGives() throws {
        let rig = try ControllerRig(userName: "john.smith", homeFolder: "/Volumes/Data/Users/john.smith")
        try rig.controller.installPrivilegeRule()
        let script = try SudoersRule.installScript(for: "john.smith", home: "/Volumes/Data/Users/john.smith")
        #expect(script.contains("'john.smith ALL=(root) NOPASSWD: "))
        #expect(script.contains("/Volumes/Data/Users/john.smith/Library/Application Support/LastTrack"))
        let prompt = PowerCommands.administratorPrompt(shellScript: script, prompt: PrivilegePromptWording.install)
        #expect(rig.runner.commands == [prompt, PowerCommands.privilegeCheck])
    }

    @Test func installRefusesAHomeTheScriptCannotCarryBeforeAnyCommand() throws {
        let rig = try ControllerRig(homeFolder: "/Users/o'brien")
        #expect(throws: PowerControlError.invalidHomeFolder("/Users/o'brien")) { try rig.controller.installPrivilegeRule() }
        #expect(rig.runner.commands.isEmpty)
    }

    @Test func cancelledPromptIsUserCancelled() throws {
        let prompt = PowerCommands.administratorPrompt(shellScript: try SudoersRule.installScript(for: "alice", home: "/Users/alice"), prompt: PrivilegePromptWording.install)
        let rig = try ControllerRig(results: [prompt: CommandResult(status: 1, stderr: "0:120: execution error: User canceled. (-128)\n")])
        #expect(throws: PowerControlError.userCancelled) { try rig.controller.installPrivilegeRule() }
        #expect(rig.runner.commands == [prompt])
    }

    @Test func installedButInvisibleRuleIsAnError() throws {
        let rig = try ControllerRig(results: [PowerCommands.privilegeCheck: sudoRefusal])
        #expect(throws: PowerControlError.ruleNotActive) { try rig.controller.installPrivilegeRule() }
    }

    @Test func removeResetsSleepDisabledInTheSamePromptWhenOwned() throws {
        let rig = try ControllerRig()
        _ = try rig.controller.setSleepDisabled(true)
        try rig.controller.removePrivilegeRule()
        let prompt = PowerCommands.administratorPrompt(shellScript: SudoersRule.removeScript(resetSleepDisabled: true), prompt: PrivilegePromptWording.remove)
        #expect(rig.runner.commands.last == prompt)
        #expect(!rig.flagExists)
        #expect(rig.runner.terminated == [4242])
    }

    @Test func removeWhenNotOwnedOnlyDeletesTheRule() throws {
        let rig = try ControllerRig()
        try rig.controller.removePrivilegeRule()
        let prompt = PowerCommands.administratorPrompt(shellScript: SudoersRule.removeScript(resetSleepDisabled: false), prompt: PrivilegePromptWording.remove)
        #expect(rig.runner.commands == [prompt])
    }

    // MARK: Idle assertion and readings

    @Test func idleAssertionIsCreatedAndReleasedOnce() throws {
        let rig = try ControllerRig()
        try rig.controller.setIdleAssertion(true)
        try rig.controller.setIdleAssertion(true)
        try rig.controller.setIdleAssertion(false)
        try rig.controller.setIdleAssertion(false)
        #expect(rig.assertions.created == [SystemPowerController.assertionName])
        #expect(rig.assertions.released == [77])
    }

    @Test func idleAssertionNameIsTheSameInEveryLanguage() throws {
        let name = "\(LastTrackVersion.appName): agents at work"
        #expect(SystemPowerController.assertionName == name)
        for language in Language.allCases {
            let rig = try ControllerRig()
            try Language.withLanguage(language) { try rig.controller.setIdleAssertion(true) }
            #expect(rig.assertions.created == [name], "\(language)")
        }
    }

    @Test func readingsFallBackFieldByField() throws {
        let probe = FakeProbe(.init(sleepDisabled: nil, lidClosed: true, battery: BatteryReading(onBattery: true, percent: 42), thermal: .serious))
        #expect(probe.readings() == PowerReadings(onBattery: true, batteryPercent: 42, thermal: .serious, lidClosed: true, sleepDisabled: false))
        let empty = FakeProbe(.init(sleepDisabled: nil, lidClosed: nil, battery: nil))
        #expect(empty.readings() == .unknown)
    }
}
