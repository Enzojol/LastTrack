import AgentWakeCore
import Foundation
import Synchronization

/// Logs every write instead of acting and remembers what was asked, so the app runs end to end
/// with `--dry-run` and tests can assert on the log.
///
/// Side-effect free: no process launch, no file outside the injected log. Every log line starts
/// with "dry-run: " followed by the exact command the system controller would have run
/// (e.g. "dry-run: /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1").
/// Readings come from `reader` when given (real, read-only values in an app launched with
/// `--dry-run`), else from `base`; either way `sleepDisabled` reports the last requested value.
/// `privilegeStatus()` returns the reader's answer, else `privilege`.
public final class DryRunPowerController: PowerControlling {
    private struct State {
        var readings: PowerReadings
        var assertionHeld = false
    }

    public let log: any EventLogging
    public let privilege: PrivilegeStatus
    public let reader: (any PowerReading)?
    private let state: Mutex<State>

    public init(
        log: any EventLogging, base: PowerReadings = .unknown, privilege: PrivilegeStatus = .installed,
        reader: (any PowerReading)? = nil
    ) {
        self.log = log
        self.privilege = privilege
        self.reader = reader
        state = Mutex(State(readings: base))
    }

    public func readings() -> PowerReadings {
        let requested = state.withLock { $0.readings }
        guard var live = reader?.readings() else { return requested }
        live.sleepDisabled = requested.sleepDisabled
        return live
    }

    public func privilegeStatus() -> PrivilegeStatus { reader?.privilegeStatus() ?? privilege }

    public var idleAssertionHeld: Bool { state.withLock { $0.assertionHeld } }

    public func setSleepDisabled(_ disabled: Bool) throws -> SleepDisabledWrite {
        log.log("dry-run: \(PowerCommands.setSleepDisabled(disabled).commandLine)")
        state.withLock { $0.readings.sleepDisabled = disabled }
        return SleepDisabledWrite(requested: disabled, actual: disabled, dryRun: true)
    }

    public func setIdleAssertion(_ held: Bool) throws {
        log.log("dry-run: idle assertion PreventUserIdleSystemSleep \(held ? "hold" : "release")")
        state.withLock { $0.assertionHeld = held }
    }

    public func releaseForQuit() throws {
        log.log("dry-run: release for quit: \(PowerCommands.setSleepDisabled(false).commandLine) if owned")
        state.withLock { $0.readings.sleepDisabled = false }
    }

    public func reconcileAtLaunch(wantSleepDisabled: Bool) throws {
        log.log("dry-run: reconcile at launch, want SleepDisabled \(wantSleepDisabled ? 1 : 0)")
    }

    public func installPrivilegeRule() throws {
        log.log("dry-run: install \(SudoersRule.path) through the administrator prompt")
    }

    public func removePrivilegeRule() throws {
        log.log("dry-run: remove \(SudoersRule.path) through the administrator prompt")
    }
}
