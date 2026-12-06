import AgentWakeCore
import Foundation

/// Real power control. Only the owner's manual end-of-build checks may exercise the writing paths;
/// tests and agents use `DryRunPowerController`.
///
/// Owner of AgentWakePower must make it:
/// - `readings()`: `SleepDisabled` and `AppleClamshellState` from IORegistry `IOPMrootDomain`,
///   battery through IOPS (`onBattery`, percent), `ThermalLevel(ProcessInfo.processInfo.thermalState)`;
///   no root, never throws, falls back to `PowerReadings.unknown` fields;
/// - `privilegeStatus()`: `/usr/bin/sudo -n -l /usr/bin/pmset -a disablesleep 1` exit 0 -> `.installed`;
/// - `setSleepDisabled`: `/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1|0` (argument array, no shell),
///   read back `SleepDisabled`, create/remove `paths.sleepDisabledOwnershipFlag`, start the detached
///   watchdog (reset to 0 when the app pid disappears) whenever 1 is set; `.permissionMissing` when sudo refuses;
/// - `setIdleAssertion`: IOPM `PreventUserIdleSystemSleep` assertion created/released once;
/// - `reconcileAtLaunch`: if the ownership flag exists and `wantSleepDisabled` is false, write 0;
/// - `installPrivilegeRule` / `removePrivilegeRule`: the single `do shell script ... with administrator
///   privileges` (temp file, `visudo -cf`, `install -m 0440 -o root -g wheel`), user name checked
///   against `^[a-z_][a-z0-9_-]*$` first (`.invalidUserName`), `.userCancelled` on cancel.
/// The app also resets to 0 on quit and SIGTERM through `setSleepDisabled(false)` when it owns the flag.
public final class SystemPowerController: PowerControlling {
    public let paths: AgentWakePaths
    public let log: any EventLogging

    public init(paths: AgentWakePaths, log: any EventLogging) {
        self.paths = paths
        self.log = log
    }

    public func readings() -> PowerReadings {
        // Stub.
        .unknown
    }

    public func privilegeStatus() -> PrivilegeStatus {
        // Stub.
        .unknown
    }

    public func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite {
        throw AgentWakeError.notImplemented("SystemPowerController.setSleepDisabled")
    }

    public func setIdleAssertion(_ held: Bool) throws {
        throw AgentWakeError.notImplemented("SystemPowerController.setIdleAssertion")
    }

    public func reconcileAtLaunch(wantSleepDisabled: Bool) throws {
        throw AgentWakeError.notImplemented("SystemPowerController.reconcileAtLaunch")
    }

    public func installPrivilegeRule() throws {
        throw AgentWakeError.notImplemented("SystemPowerController.installPrivilegeRule")
    }

    public func removePrivilegeRule() throws {
        throw AgentWakeError.notImplemented("SystemPowerController.removePrivilegeRule")
    }
}
