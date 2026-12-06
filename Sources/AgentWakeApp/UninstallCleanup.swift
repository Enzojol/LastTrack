import AgentWakeControl
import AgentWakeCore
import AgentWakePower
import Foundation

/// `AgentWakeApp --uninstall-cleanup`, run by `scripts/uninstall.sh` after the app has quit, so the
/// script itself never calls sudo:
/// 1. resets SleepDisabled to 0 if AgentWake still owns it (through the sudoers rule, no password);
/// 2. removes `/etc/sudoers.d/agentwake` through the single administrator prompt, unless
///    `--keep-privilege` is given (that prompt also resets SleepDisabled when still owned).
enum UninstallCleanup {
    static func run(dryRun: Bool, keepPrivilege: Bool) -> Int32 {
        let paths = AgentWakePaths.current(dryRun: dryRun)
        if (try? ControlClient(socketPath: paths.controlSocket).send(.status, timeout: 2)) != nil {
            say("AgentWake tourne encore : quittez-le avant le nettoyage.")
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
        if keepPrivilege {
            if ruleExists { say("Règle sudo conservée : \(SudoersRule.path)") }
        } else if ruleExists || dryRun {
            if !dryRun { say("Une fenêtre administrateur va s’ouvrir pour retirer \(SudoersRule.path).") }
            do {
                try power.removePrivilegeRule()
            } catch PowerControlError.userCancelled {
                say("Retrait annulé : la règle sudo reste en place.")
                status = 1
            } catch {
                log.log("uninstall: sudoers rule removal failed: \(error)")
                status = 1
            }
        }

        if FileManager.default.fileExists(atPath: paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)) {
            say("SleepDisabled n’a pas pu être remis à 0. À faire à la main : sudo pmset -a disablesleep 0")
            status = 1
        }
        return status
    }

    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
