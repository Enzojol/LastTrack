import AgentWakeCore
import Darwin
import Dispatch
import Foundation
import Synchronization

public enum ControlServerError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A Unix socket path must fit in `sun_path` (103 bytes).
    case socketPathTooLong(String)
    /// Another process is already answering on this socket.
    case alreadyRunning
    /// Something that is not a socket sits at the path; it is never deleted.
    case pathOccupied(String)
    case system(operation: String, errno: Int32)

    public var description: String {
        switch self {
        case .socketPathTooLong(let path): "socket path too long: \(path)"
        case .alreadyRunning: "another instance is already listening"
        case .pathOccupied(let path): "not a socket, left untouched: \(path)"
        case .system(let operation, let code): "\(operation) failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Answers the control protocol on a Unix domain socket: one JSON request line in, one JSON
/// response line out, then the connection closes.
///
/// Built on plain POSIX sockets and dispatch rather than NWListener: NWListener leaves its socket
/// file behind and refuses to take over a stale one (research/swiftpm-menubar.md section 6), and
/// every handler here is `@Sendable` so nothing inherits main-actor isolation and trips the
/// libdispatch queue assertion described in section 7.
public final class ControlServer: Sendable {
    public typealias Handler = @Sendable (ControlRequest) async -> ControlResponse

    public let socketPath: URL
    public let handler: Handler

    /// How long one client may take to send its line, and to receive the answer.
    let connectionTimeout: TimeInterval

    private struct Listening {
        let source: any DispatchSourceRead
        let device: dev_t
        let inode: ino_t
    }

    private let listening = Mutex<Listening?>(nil)
    private let acceptQueue = DispatchQueue(label: "agentwake.control.accept")
    private let connectionQueue = DispatchQueue(label: "agentwake.control.connection", attributes: .concurrent)

    public convenience init(socketPath: URL, handler: @escaping Handler) {
        self.init(socketPath: socketPath, connectionTimeout: 5, handler: handler)
    }

    init(socketPath: URL, connectionTimeout: TimeInterval, handler: @escaping Handler) {
        self.socketPath = socketPath
        self.connectionTimeout = connectionTimeout
        self.handler = handler
    }

    /// Creates or tightens the folder (0700), removes a stale socket file, binds, restricts the socket
    /// to its owner (0600) and starts accepting. Calling it again while running does nothing.
    public func start() throws {
        try listening.withLock { current in
            if current != nil { return }
            current = try bindAndListen()
        }
    }

    /// Stops accepting and removes the socket file. Idempotent.
    public func stop() {
        let previous = listening.withLock { current -> Listening? in
            defer { current = nil }
            return current
        }
        guard let previous else { return }
        previous.source.cancel()
        // Only remove our own file: a successor may already have bound the same path.
        var info = stat()
        if lstat(socketPath.path, &info) == 0, info.st_dev == previous.device, info.st_ino == previous.inode {
            unlink(socketPath.path)
        }
    }

    // MARK: Binding

    private func bindAndListen() throws -> Listening {
        let path = socketPath.path
        guard let (address, length) = SocketSupport.makeAddress(path: path) else {
            throw ControlServerError.socketPathTooLong(path)
        }
        try prepareFolder()
        try removeStaleSocket(at: path, address: address, length: length)

        guard let fd = SocketSupport.makeSocket() else {
            throw ControlServerError.system(operation: "socket", errno: errno)
        }
        func fail(_ operation: String, unlinking: Bool) -> ControlServerError {
            let code = errno
            close(fd)
            if unlinking { unlink(path) }
            return .system(operation: operation, errno: code)
        }
        if SocketSupport.bind(fd: fd, address: address, length: length) != 0 { throw fail("bind", unlinking: false) }
        // Not connectable until listen(), so there is no window where the mode is too wide.
        if chmod(path, 0o600) != 0 { throw fail("chmod", unlinking: true) }
        if Darwin.listen(fd, 64) != 0 { throw fail("listen", unlinking: true) }

        var info = stat()
        if lstat(path, &info) != 0 { throw fail("lstat", unlinking: true) }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { @Sendable [weak self] in self?.acceptPending(on: fd) }
        source.setCancelHandler { @Sendable in close(fd) }
        source.resume()
        return Listening(source: source, device: info.st_dev, inode: info.st_ino)
    }

    private func prepareFolder() throws {
        let folder = socketPath.deletingLastPathComponent().standardizedFileURL
        var info = stat()
        if lstat(folder.path, &info) != 0 {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw ControlServerError.system(operation: "mkdir", errno: Int32(truncatingIfNeeded: (error as NSError).code))
            }
            chmod(folder.path, 0o700)
            return
        }
        // The app support folder may already exist (another module can create it first with the
        // umask's 0755), so tighten it too, but never a folder owned by someone else or the home
        // folder itself.
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).standardizedFileURL
        let isOwnFolder = (info.st_mode & S_IFMT) == S_IFDIR && info.st_uid == getuid()
        if isOwnFolder, folder.path != home.path, (info.st_mode & 0o077) != 0 {
            chmod(folder.path, 0o700)
        }
    }

    /// A leftover file from a crashed run would make bind fail with EADDRINUSE. A live listener
    /// answers connect, so it is never stolen from.
    private func removeStaleSocket(at path: String, address: sockaddr_un, length: socklen_t) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard (info.st_mode & S_IFMT) == S_IFSOCK else { throw ControlServerError.pathOccupied(path) }
        if let probe = SocketSupport.makeSocket() {
            defer { close(probe) }
            if SocketSupport.connect(fd: probe, address: address, length: length) == 0 {
                throw ControlServerError.alreadyRunning
            }
        }
        unlink(path)
    }

    // MARK: Serving

    private func acceptPending(on listenFD: Int32) {
        while true {
            let client = accept(listenFD, nil, nil)
            if client < 0 { return }  // EAGAIN: drained. Anything else: next event retries.
            SocketSupport.configure(client)
            connectionQueue.async { [self] in serve(client) }
        }
    }

    private func serve(_ fd: Int32) {
        let deadline = SocketSupport.deadline(after: connectionTimeout)
        let line: Data
        switch SocketSupport.readLine(fd: fd, maxBytes: ControlWire.maxLineBytes, deadline: deadline) {
        case .line(let data):
            line = data
        case .endOfStream(let data):
            // A client that sends its JSON without a newline and half-closes is still served;
            // one that sends nothing is just gone.
            guard !data.isEmpty else { return drop(fd) }
            line = data
        case .tooLong:
            return reply(.failure(.badRequest, "Requête trop longue."), on: fd)
        case .timeout:
            return reply(.failure(.badRequest, "Requête incomplète : délai dépassé."), on: fd)
        case .failed:
            return drop(fd)
        }

        let request: ControlRequest
        do {
            request = try ControlWire.decodeLine(ControlRequest.self, from: line)
        } catch {
            return reply(.failure(.badRequest, "Requête invalide."), on: fd)
        }

        let handler = handler
        Task { @Sendable [self] in
            let response = await handler(request)
            reply(response, on: fd)
        }
    }

    private func drop(_ fd: Int32) {
        close(fd)
    }

    private func reply(_ response: ControlResponse, on fd: Int32) {
        let data: Data
        do {
            data = try ControlWire.encodeLine(response)
        } catch {
            data = (try? ControlWire.encodeLine(ControlResponse.failure(.internalError, "Réponse illisible."))) ?? Data("{}\n".utf8)
        }
        connectionQueue.async { [timeout = connectionTimeout] in
            SocketSupport.writeAll(fd: fd, data: data, deadline: SocketSupport.deadline(after: timeout))
            shutdown(fd, SHUT_WR)
            close(fd)
        }
    }
}
