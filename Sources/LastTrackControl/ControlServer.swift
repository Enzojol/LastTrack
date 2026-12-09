import LastTrackCore
import Darwin
import Dispatch
import Foundation

public enum ControlServerError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A Unix socket path must fit in `sun_path` (103 bytes).
    case socketPathTooLong(String)
    /// Another process holds the instance lock, or is already answering on this socket.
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
/// Only one instance may own the socket: `start()` first takes an exclusive `flock` on `lockPath`
/// and keeps it until `stop()` (or the end of the process), so a second instance is turned away
/// even while the first is between bind and listen, and the socket file is only ever removed or
/// replaced by the lock holder.
///
/// Built on plain POSIX sockets and dispatch rather than NWListener: NWListener leaves its socket
/// file behind and refuses to take over a stale one (research/swiftpm-menubar.md section 6), and
/// every handler here is `@Sendable` so nothing inherits main-actor isolation and trips the
/// libdispatch queue assertion described in section 7.
public final class ControlServer: Sendable {
    /// The request, and the language its reply's sentences must be written in (from the line's
    /// optional `language` field, English when absent).
    public typealias Handler = @Sendable (ControlRequest, Language) async -> ControlResponse

    public let socketPath: URL
    /// Instance lock, next to the socket by default (`control.sock` -> `control.lock`).
    public let lockPath: URL
    public let handler: Handler

    /// How long one client may take to send its line, and to receive the answer.
    let connectionTimeout: TimeInterval

    /// How many connections may wait the whole `connectionTimeout` for their request line at once.
    /// A waiting connection holds a dispatch worker in a blocking read, and the process has 64
    /// such workers in all: without a bound, a few dozen clients that connect and say nothing
    /// would take every one and hold up a valid request for the whole timeout. The CLI and the app
    /// send their line as soon as they connect, so the bound is only reached by such clients or a
    /// large burst.
    static let maxWaitingConnections = 16
    /// How long a connection past that bound has to send its line before it is closed unanswered.
    /// Short, so silent clients past the bound free their worker almost at once, and long enough
    /// for a real client, whose line is usually there before it is read.
    static let crowdedReadTimeout: TimeInterval = 0.5

    private struct Listening {
        let source: any DispatchSourceRead
        let device: dev_t
        let inode: ino_t
    }

    private let listening = Locked<Listening?>(nil)
    /// Descriptor holding the instance lock, -1 when not held. Kept after a failed bind so a
    /// second instance still sees this one.
    private let lockFD = Locked<Int32>(-1)
    /// Connections currently allowed the whole timeout to send their line.
    private let waitingCount = Locked(0)
    private let acceptQueue = DispatchQueue(label: "lasttrack.control.accept")
    private let connectionQueue = DispatchQueue(label: "lasttrack.control.connection", attributes: .concurrent)

    public convenience init(socketPath: URL, lockPath: URL? = nil, handler: @escaping Handler) {
        self.init(socketPath: socketPath, lockPath: lockPath, connectionTimeout: 5, handler: handler)
    }

    init(socketPath: URL, lockPath: URL? = nil, connectionTimeout: TimeInterval, handler: @escaping Handler) {
        self.socketPath = socketPath
        self.lockPath = lockPath ?? Self.defaultLockPath(for: socketPath)
        self.connectionTimeout = connectionTimeout
        self.handler = handler
    }

    deinit {
        let fd = lockFD.withLock { $0 }
        if fd >= 0 { close(fd) }
    }

    static func defaultLockPath(for socketPath: URL) -> URL {
        let base = socketPath.pathExtension == "sock" ? socketPath.deletingPathExtension() : socketPath
        return base.appendingPathExtension("lock")
    }

    /// Creates or tightens the folder (0700), takes the instance lock, removes a stale socket file,
    /// binds, restricts the socket to its owner (0600) and starts accepting. Calling it again while
    /// running does nothing. Throws `alreadyRunning` when another instance holds the lock.
    public func start() throws {
        try listening.withLock { current in
            if current != nil { return }
            current = try bindAndListen()
        }
    }

    /// Stops accepting, removes the socket file and gives the lock back. Idempotent.
    public func stop() {
        let previous = listening.withLock { current -> Listening? in
            defer { current = nil }
            return current
        }
        if let previous {
            previous.source.cancel()
            // Only remove our own file: a successor may already have bound the same path.
            var info = stat()
            if lstat(socketPath.path, &info) == 0, info.st_dev == previous.device, info.st_ino == previous.inode {
                unlink(socketPath.path)
            }
        }
        releaseLock()
    }

    // MARK: Instance lock

    /// Opens the lock file and takes `flock(LOCK_EX | LOCK_NB)` on it, once; the descriptor is
    /// kept until `stop()`. `EWOULDBLOCK` means another instance holds it.
    private func acquireLock() throws {
        try lockFD.withLock { fd in
            if fd >= 0 { return }
            let opened = open(lockPath.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard opened >= 0 else { throw ControlServerError.system(operation: "open lock", errno: errno) }
            var result: Int32
            repeat { result = flock(opened, LOCK_EX | LOCK_NB) } while result != 0 && errno == EINTR
            guard result == 0 else {
                let code = errno
                close(opened)
                if code == EWOULDBLOCK { throw ControlServerError.alreadyRunning }
                throw ControlServerError.system(operation: "flock", errno: code)
            }
            fd = opened
        }
    }

    private func releaseLock() {
        lockFD.withLock { fd in
            if fd >= 0 { close(fd) }
            fd = -1
        }
    }

    // MARK: Binding

    private func bindAndListen() throws -> Listening {
        let path = socketPath.path
        guard let (address, length) = SocketSupport.makeAddress(path: path) else {
            throw ControlServerError.socketPathTooLong(path)
        }
        try prepareFolder()
        try acquireLock()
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

    /// A leftover file from a crashed run would make bind fail with EADDRINUSE. Called only while
    /// holding the instance lock, so any socket file that does not answer is stale and is removed,
    /// whatever made the probe fail. One that answers (an older build without the lock) is never
    /// stolen from.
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
        let patient = waitingCount.withLock { count in
            guard count < Self.maxWaitingConnections else { return false }
            count += 1
            return true
        }
        let wait = patient ? connectionTimeout : min(connectionTimeout, Self.crowdedReadTimeout)
        let outcome = SocketSupport.readLine(fd: fd, maxBytes: ControlWire.maxLineBytes, deadline: SocketSupport.deadline(after: wait))
        // Given back whatever the outcome, before any path below.
        if patient { waitingCount.withLock { $0 -= 1 } }

        let line: Data
        switch outcome {
        case .line(let data):
            line = data
        case .endOfStream(let data):
            // A client that sends its JSON without a newline and half-closes is still served;
            // one that sends nothing is just gone.
            guard !data.isEmpty else { return drop(fd) }
            line = data
        case .tooLong:
            return reply(.failure(.badRequest, English().requestTooLong), on: fd)
        case .timeout:
            // Past the bound, a client that has said nothing in time is refused by closing it.
            guard patient else { return drop(fd) }
            return reply(.failure(.badRequest, English().requestIncomplete), on: fd)
        case .failed:
            return drop(fd)
        }

        let language = ControlWire.language(of: line)
        let request: ControlRequest
        do {
            request = try ControlWire.decodeLine(ControlRequest.self, from: line)
        } catch {
            return reply(.failure(.badRequest, language.strings.requestInvalid), on: fd)
        }

        let handler = handler
        Task { @Sendable [self] in
            let response = await handler(request, language)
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
            data = (try? ControlWire.encodeLine(ControlResponse.failure(.internalError, English().replyUnreadable))) ?? Data("{}\n".utf8)
        }
        connectionQueue.async { [timeout = connectionTimeout] in
            SocketSupport.writeAll(fd: fd, data: data, deadline: SocketSupport.deadline(after: timeout))
            shutdown(fd, SHUT_WR)
            close(fd)
        }
    }
}
