import Foundation
import IOKit.pwr_mgt

/// Creates and releases one IOPM assertion. Injected so tests never touch power management.
public protocol IdleAssertionCreating: Sendable {
    /// Returns the assertion id, or the IOReturn code on failure.
    func create(name: String) -> Result<UInt32, IdleAssertionError>
    func release(_ id: UInt32)
}

public struct IdleAssertionError: Error, Equatable, Sendable {
    public var code: Int32
    public init(code: Int32) { self.code = code }
}

/// `PreventUserIdleSystemSleep`: keeps the Mac from idle-sleeping while lid-awake holds. The kernel
/// drops it if the app dies, so it needs no cleanup beyond release.
public struct IOPMIdleAssertion: IdleAssertionCreating {
    public init() {}

    public func create(name: String) -> Result<UInt32, IdleAssertionError> {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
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
