import LastTrackCore
import Darwin
import Foundation

/// Locks the screen when the lid closes during this app's lid-closed hold (F10): the login
/// framework's immediate-lock call, resolved at run time; if it cannot be resolved, or reports a
/// failure, the display sleeps instead (`PowerCommands.displaySleepNow`), which locks when the
/// owner's Lock Screen setting asks for the password at once. Never called by a test or an agent:
/// the real lock is one of the owner's manual checks (docs/TESTING.md).
public struct SystemScreenLocker: ScreenLocking {
    public let log: any EventLogging
    public let resolver: any ScreenLockResolving
    public let runner: any CommandRunning
    public let preferences: any PreferenceReading

    public init(
        log: any EventLogging, resolver: any ScreenLockResolving = LoginFrameworkLock(),
        runner: any CommandRunning = SystemCommandRunner(), preferences: any PreferenceReading = SystemPreferenceReader()
    ) {
        self.log = log
        self.resolver = resolver
        self.runner = runner
        self.preferences = preferences
    }

    public func lockScreen() -> ScreenLockOutcome {
        if let lock = resolver.immediateLock() {
            let status = lock()
            if status == 0 {
                log.log("lock: screen locked")
                return .locked
            }
            log.log("lock: immediate lock returned \(status), sleeping the display instead")
        } else {
            log.log("lock: immediate lock not available, sleeping the display instead")
        }
        let result = runner.run(PowerCommands.displaySleepNow)
        if result.succeeded { return .displaySlept }
        let why = result.timedOut ? "timed out" : "exit \(result.status)"
        log.log("lock: \(PowerCommands.displaySleepNow.commandLine) failed: \(why)")
        return .failed(why)
    }

    /// Read from the screen saver preferences without privilege: `askForPassword` and
    /// `askForPasswordDelay`. Recent macOS keeps this setting elsewhere, out of reach without
    /// privilege; the keys are then missing and the answer is nil (cannot be told).
    public func passwordRequiredImmediately() -> Bool? {
        Self.passwordRequiredImmediately(
            askForPassword: preferences.integer(Self.askForPasswordKey, domain: Self.screenSaverDomain),
            delay: preferences.integer(Self.askForPasswordDelayKey, domain: Self.screenSaverDomain))
    }

    public static let screenSaverDomain = "com.apple.screensaver"
    public static let askForPasswordKey = "askForPassword"
    public static let askForPasswordDelayKey = "askForPasswordDelay"

    /// False when no password is asked; true when it is asked with no delay; nil when either value
    /// is missing.
    public static func passwordRequiredImmediately(askForPassword: Int?, delay: Int?) -> Bool? {
        guard let askForPassword else { return nil }
        if askForPassword == 0 { return false }
        guard let delay else { return nil }
        return delay <= 0
    }
}

/// Finds the immediate-lock entry point. Injected so tests never reach the real one.
public protocol ScreenLockResolving: Sendable {
    /// The lock call (returns 0 on success), or nil when it cannot be resolved on this system.
    func immediateLock() -> (@Sendable () -> Int32)?
}

/// `SACLockScreenImmediate` in the login framework, the call the menu's Lock Screen item uses.
/// Looked up with `dlopen`/`dlsym` on demand, so a system without it costs nothing and falls back.
public struct LoginFrameworkLock: ScreenLockResolving {
    public static let frameworkPath = "/System/Library/PrivateFrameworks/login.framework/login"
    public static let symbol = "SACLockScreenImmediate"

    public init() {}

    public func immediateLock() -> (@Sendable () -> Int32)? {
        // The handle is kept open for the life of the process: the function must stay mapped.
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY), let address = dlsym(handle, Self.symbol) else {
            return nil
        }
        typealias LockFunction = @convention(c) () -> Int32
        let function = unsafeBitCast(address, to: LockFunction.self)
        return { function() }
    }
}

/// One integer from another domain's preferences, read without privilege. Injected for tests.
public protocol PreferenceReading: Sendable {
    func integer(_ key: String, domain: String) -> Int?
}

public struct SystemPreferenceReader: PreferenceReading {
    public init() {}

    public func integer(_ key: String, domain: String) -> Int? {
        guard let value = CFPreferencesCopyAppValue(key as CFString, domain as CFString) else { return nil }
        return (value as? NSNumber)?.intValue
    }
}

/// Dry run: logs what it would have done.
public struct DryRunScreenLocker: ScreenLocking {
    public let log: any EventLogging
    public let preferences: any PreferenceReading

    public init(log: any EventLogging, preferences: any PreferenceReading = SystemPreferenceReader()) {
        self.log = log
        self.preferences = preferences
    }

    public func lockScreen() -> ScreenLockOutcome {
        log.log("dry-run: lock the screen (login framework immediate lock, else \(PowerCommands.displaySleepNow.commandLine))")
        return .loggedOnly
    }

    /// Reading is harmless, so a dry run reports the real answer as doctor would.
    public func passwordRequiredImmediately() -> Bool? {
        SystemScreenLocker.passwordRequiredImmediately(
            askForPassword: preferences.integer(SystemScreenLocker.askForPasswordKey, domain: SystemScreenLocker.screenSaverDomain),
            delay: preferences.integer(SystemScreenLocker.askForPasswordDelayKey, domain: SystemScreenLocker.screenSaverDomain))
    }
}

extension PowerModule {
    public static func screenLocker(dryRun: Bool, log: any EventLogging) -> any ScreenLocking {
        dryRun ? DryRunScreenLocker(log: log) : SystemScreenLocker(log: log)
    }
}
