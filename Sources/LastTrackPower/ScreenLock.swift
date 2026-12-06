import LastTrackCore
import Foundation

/// Locks the screen when the lid closes during this app's lid-closed hold (F10): the login
/// framework's immediate-lock call, resolved at run time; if it cannot be resolved, the display
/// sleeps instead (`PowerCommands.displaySleepNow`). Never called by a test or an agent: the real
/// lock is one of the owner's manual checks (docs/TESTING.md).
///
/// Not written yet: the power lane fills `lockScreen()` and `passwordRequiredImmediately()` (read
/// without privilege, nil when it cannot be told). Until then it locks nothing.
public struct SystemScreenLocker: ScreenLocking {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func lockScreen() -> ScreenLockOutcome {
        log.log("lock: \(LastTrackError.notImplemented("SystemScreenLocker.lockScreen"))")
        return .failed("not implemented")
    }

    public func passwordRequiredImmediately() -> Bool? { nil }
}

/// Dry run: logs what it would have done.
public struct DryRunScreenLocker: ScreenLocking {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func lockScreen() -> ScreenLockOutcome {
        log.log("dry-run: lock the screen (login framework immediate lock, else \(PowerCommands.displaySleepNow.commandLine))")
        return .loggedOnly
    }

    public func passwordRequiredImmediately() -> Bool? { nil }
}

extension PowerModule {
    public static func screenLocker(dryRun: Bool, log: any EventLogging) -> any ScreenLocking {
        dryRun ? DryRunScreenLocker(log: log) : SystemScreenLocker(log: log)
    }
}
