import os

/// A value behind a lock, for state shared across threads.
///
/// `Synchronization.Mutex` needs macOS 15; this wraps `OSAllocatedUnfairLock` (macOS 13) so the
/// package can target older systems. Like `Mutex`, it is not recursive: never call `withLock` on
/// the same instance from inside its own closure.
public final class Locked<Value>: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var value: Value

    public init(_ value: Value) {
        self.value = value
    }

    /// Runs `body` with exclusive access to the value.
    public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
