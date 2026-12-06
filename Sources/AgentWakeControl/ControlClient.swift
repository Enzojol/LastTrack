import AgentWakeCore
import Darwin
import Foundation

public enum ControlClientError: Error, Equatable, Sendable {
    /// No socket file (ENOENT) or nobody listening (ECONNREFUSED): the app is not running.
    case appUnreachable
    case timeout
    case malformedResponse
}

/// One request, one response, over the control socket. Used by the CLI.
///
/// Blocking and synchronous on purpose: the CLI is a one-shot. Connecting to a missing or dead
/// socket fails at once (no retry), so "app not running" is cheap to detect.
public struct ControlClient: Sendable {
    public let socketPath: URL

    public init(socketPath: URL) {
        self.socketPath = socketPath
    }

    /// `language`: the language of the reply's sentences; nil leaves the field out (English).
    public func send(_ request: ControlRequest, language: Language? = nil, timeout: TimeInterval = 5) throws -> ControlResponse {
        let deadline = SocketSupport.deadline(after: timeout)
        guard let (address, length) = SocketSupport.makeAddress(path: socketPath.path),
              let fd = SocketSupport.makeSocket()
        else { throw ControlClientError.appUnreachable }
        defer { close(fd) }

        try connect(fd, address: address, length: length, deadline: deadline)

        let payload: Data
        do { payload = try ControlWire.encodeLine(request, language: language) } catch { throw ControlClientError.malformedResponse }
        guard SocketSupport.writeAll(fd: fd, data: payload, deadline: deadline) else {
            // The server went away between accept and our write, or never read.
            throw ContinuousClock.now >= deadline ? ControlClientError.timeout : ControlClientError.appUnreachable
        }

        let line: Data
        switch SocketSupport.readLine(fd: fd, maxBytes: ControlWire.maxLineBytes, deadline: deadline) {
        case .line(let data): line = data
        case .endOfStream(let data) where !data.isEmpty: line = data
        case .endOfStream, .tooLong, .failed: throw ControlClientError.malformedResponse
        case .timeout: throw ControlClientError.timeout
        }
        do {
            return try ControlWire.decodeLine(ControlResponse.self, from: line)
        } catch {
            throw ControlClientError.malformedResponse
        }
    }

    private func connect(_ fd: Int32, address: sockaddr_un, length: socklen_t, deadline: ContinuousClock.Instant) throws {
        // A full accept backlog answers EAGAIN on a non-blocking socket: retry until the deadline.
        while true {
            if SocketSupport.connect(fd: fd, address: address, length: length) == 0 { return }
            switch errno {
            case EAGAIN, EINTR:
                if ContinuousClock.now >= deadline { throw ControlClientError.timeout }
                usleep(10_000)
            case EINPROGRESS:
                switch SocketSupport.wait(fd: fd, events: Int16(POLLOUT), deadline: deadline) {
                case .timeout: throw ControlClientError.timeout
                case .failed: throw ControlClientError.appUnreachable
                case .ready:
                    var code: Int32 = 0
                    var size = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &size)
                    if code == 0 { return }
                    throw ControlClientError.appUnreachable
                }
            default:
                // ENOENT, ECONNREFUSED, ENOTSOCK, EACCES: nobody to talk to.
                throw ControlClientError.appUnreachable
            }
        }
    }
}
