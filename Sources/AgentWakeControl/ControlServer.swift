import AgentWakeCore
import Foundation

/// Answers the control protocol on a Unix domain socket.
///
/// Owner of AgentWakeControl must make it:
/// - `start()`: create the socket's folder with mode 0700, `unlink` a stale socket file, bind and
///   listen on `socketPath`, chmod the socket 0600, accept connections off the main actor
///   (handlers marked `@Sendable`, see research/swiftpm-menubar.md section 7);
/// - per connection: read one line (at most `ControlWire.maxLineBytes`), decode a `ControlRequest`
///   with `ControlWire`; on a decode error answer `.failure(.badRequest, ...)` without calling the
///   handler; otherwise await `handler(request)`; write the response with `ControlWire.encodeLine`;
///   close. A slow or silent client must not block other clients (per-connection timeout);
/// - `stop()`: stop accepting, close, unlink the socket file. Idempotent.
public final class ControlServer: Sendable {
    public typealias Handler = @Sendable (ControlRequest) async -> ControlResponse

    public let socketPath: URL
    public let handler: Handler

    public init(socketPath: URL, handler: @escaping Handler) {
        self.socketPath = socketPath
        self.handler = handler
    }

    public func start() throws {
        throw AgentWakeError.notImplemented("ControlServer.start")
    }

    public func stop() {
        // Stub: nothing was started.
    }
}
