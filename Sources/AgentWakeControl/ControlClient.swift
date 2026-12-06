import AgentWakeCore
import Foundation

public enum ControlClientError: Error, Equatable, Sendable {
    /// No socket file (ENOENT) or nobody listening (ECONNREFUSED): the app is not running.
    case appUnreachable
    case timeout
    case malformedResponse
}

/// One request, one response, over the control socket. Used by the CLI.
///
/// Owner of AgentWakeControl must make `send` connect to `socketPath` (POSIX `socket`/`connect`,
/// no shell), write `ControlWire.encodeLine(request)`, read one line back within `timeout` seconds,
/// decode it with `ControlWire.decodeLine(ControlResponse.self, ...)`, and map failures:
/// ENOENT / ECONNREFUSED -> `.appUnreachable` (fast, no retry), deadline -> `.timeout`,
/// undecodable -> `.malformedResponse`. Blocking and synchronous on purpose: the CLI is a one-shot.
public struct ControlClient: Sendable {
    public let socketPath: URL

    public init(socketPath: URL) {
        self.socketPath = socketPath
    }

    public func send(_ request: ControlRequest, timeout: TimeInterval = 5) throws -> ControlResponse {
        throw AgentWakeError.notImplemented("ControlClient.send")
    }
}
