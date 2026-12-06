import LastTrackControl
import LastTrackCore
import LastTrackPower
import Foundation

/// `LastTrackApp --uninstall-cleanup`, run by `scripts/uninstall.sh` after the app has quit, so the
/// script itself never calls sudo:
/// 1. resets SleepDisabled to 0 if Last Track still owns it (through the sudoers rule, no password);
/// 2. removes `/etc/sudoers.d/lasttrack` and the boot-reset daemon
///    (`/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist`) through the single administrator
///    prompt, unless `--keep-privilege` is given (that prompt also resets SleepDisabled when still
///    owned).
enum UninstallCleanup {
    static func run(dryRun: Bool, keepPrivilege: Bool) -> Int32 {
        let paths = LastTrackPaths.current(dryRun: dryRun)
        let t = L10n.current
        if (try? ControlClient(socketPath: paths.controlSocket).send(.status, timeout: 2)) != nil {
            say(t.stillRunning)
            return CLIExitCode.refused.rawValue
        }
        let log = FileEventLog(url: paths.logFile, echoToStandardError: true)
        defer { log.close() }
        let power = PowerModule.controller(dryRun: dryRun, paths: paths, log: log)
        var status = CLIExitCode.ok.rawValue

        do {
            try power.reconcileAtLaunch(wantSleepDisabled: false)
        } catch {
            log.log("uninstall: SleepDisabled reset failed: \(error)")
            status = 1
        }

        let ruleExists = FileManager.default.fileExists(atPath: SudoersRule.path)
        let daemonExists = BootResetDaemon.isInstalled
        if keepPrivilege {
            if ruleExists { say(t.ruleKept(SudoersRule.path)) }
            if daemonExists { say(t.bootResetKept(BootResetDaemon.path)) }
        } else if ruleExists || daemonExists || dryRun {
            if !dryRun { say(t.adminWindowWillOpen(removing: SudoersRule.path, and: BootResetDaemon.path)) }
            do {
                try power.removePrivilegeRule()
            } catch PowerControlError.userCancelled {
                say(t.removalCancelled)
                status = 1
            } catch {
                log.log("uninstall: sudoers rule removal failed: \(error)")
                status = 1
            }
        }

        if !paths.existingOwnershipFlags().isEmpty {
            say(t.resetByHand)
            status = 1
        }
        return status
    }

    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
