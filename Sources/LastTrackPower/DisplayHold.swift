import LastTrackCore
import Foundation
import IOKit.pwr_mgt

/// `PreventUserIdleDisplaySleep` while work is present and the lid is open (F9,
/// `Settings.keepDisplayOn`). An assertion, like the idle one: no privilege, no power setting
/// written, dropped by the kernel if the app dies.
public final class SystemDisplayHold: DisplayHolding {
    public static let assertionName = "\(LastTrackVersion.appName): keep the display on while agents work"

    public let log: any EventLogging
    private let assertions: any IdleAssertionCreating
    private let assertionID = Locked<UInt32?>(nil)

    public init(log: any EventLogging, assertions: any IdleAssertionCreating = IOPMDisplayAssertion()) {
        self.log = log
        self.assertions = assertions
    }

    /// Creates the assertion on true, releases it on false; repeating either is a no-op.
    public func setDisplayHold(_ held: Bool) throws {
        try assertionID.withLock { id in
            if held, id == nil {
                switch assertions.create(name: Self.assertionName) {
                case .success(let created): id = created
                case .failure(let error):
                    throw PowerControlError.commandFailed(command: "IOPMAssertionCreateWithName", status: error.code)
                }
            } else if !held, let held = id {
                assertions.release(held)
                id = nil
            }
        }
    }

    public var isHeld: Bool { assertionID.withLock { $0 != nil } }
}

/// The display assertion itself, the twin of `IOPMIdleAssertion`.
public struct IOPMDisplayAssertion: IdleAssertionCreating {
    public init() {}

    public func create(name: String) -> Result<UInt32, IdleAssertionError> {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name as CFString,
            &id
        )
        return result == kIOReturnSuccess ? .success(id) : .failure(IdleAssertionError(code: result))
    }

    public func release(_ id: UInt32) {
        IOPMAssertionRelease(id)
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
