import LastTrackCore
import Foundation

/// `PreventUserIdleDisplaySleep` while work is present and the lid is open (F9,
/// `Settings.keepDisplayOn`). An assertion, like the idle one: no privilege, no power setting
/// written, dropped by the kernel if the app dies.
///
/// Not written yet: the power lane fills `setDisplayHold` (one assertion through
/// `IdleAssertionCreating`-style injection, created on true, released on false). Until then it
/// throws, so nothing is held.
public final class SystemDisplayHold: DisplayHolding {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func setDisplayHold(_ held: Bool) throws {
        throw LastTrackError.notImplemented("SystemDisplayHold.setDisplayHold")
    }
}

/// Dry run: logs instead of asserting.
public struct DryRunDisplayHold: DisplayHolding {
    public let log: any EventLogging

    public init(log: any EventLogging) { self.log = log }

    public func setDisplayHold(_ held: Bool) throws {
        log.log("dry-run: display assertion PreventUserIdleDisplaySleep \(held ? "hold" : "release")")
    }
}

extension PowerModule {
    public static func displayHold(dryRun: Bool, log: any EventLogging) -> any DisplayHolding {
        dryRun ? DryRunDisplayHold(log: log) : SystemDisplayHold(log: log)
    }
}
