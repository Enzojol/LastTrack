import LastTrackCore
import Darwin
import Foundation

/// Thin POSIX helpers shared by the server and the client. Every wait goes through `poll` with an
/// absolute deadline, so no call can block longer than the caller allowed.
enum SocketSupport {
    /// `sun_path` holds 104 bytes on macOS, terminator included.
    static func makeAddress(path: String) -> (address: sockaddr_un, length: socklen_t)? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = UInt8(bitPattern: byte) }
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        return (address, length)
    }

    /// A close-on-exec, non-blocking, SIGPIPE-free stream socket. The app spawns helper processes
    /// and must not leak the listening descriptor into them.
    static func makeSocket() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        configure(fd)
        return fd
    }

    static func configure(_ fd: Int32) {
        _ = fcntl(fd, F_SETFD, fcntl(fd, F_GETFD) | FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func connect(fd: Int32, address: sockaddr_un, length: socklen_t) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
        }
    }

    static func bind(fd: Int32, address: sockaddr_un, length: socklen_t) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) }
        }
    }

    enum Wait { case ready, timeout, failed(Int32) }

    static func wait(fd: Int32, events: Int16, deadline: ContinuousClock.Instant) -> Wait {
        while true {
            let remaining = ContinuousClock.now.duration(to: deadline)
            let millis = Int32(clamping: max(0, remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000))
            var descriptor = pollfd(fd: fd, events: events, revents: 0)
            let result = poll(&descriptor, 1, millis)
            if result > 0 { return .ready }
            if result == 0 { return .timeout }
            if errno != EINTR { return .failed(errno) }
        }
    }

    enum ReadOutcome {
        /// A line, newline stripped.
        case line(Data)
        /// The peer closed first; whatever arrived (possibly nothing).
        case endOfStream(Data)
        case tooLong
        case timeout
        case failed(Int32)
    }

    /// Reads until the first "\n", at most `maxBytes` of payload.
    static func readLine(fd: Int32, maxBytes: Int, deadline: ContinuousClock.Instant) -> ReadOutcome {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            switch wait(fd: fd, events: Int16(POLLIN), deadline: deadline) {
            case .timeout: return .timeout
            case .failed(let code): return .failed(code)
            case .ready: break
            }
            let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count == 0 { return .endOfStream(buffer) }
            if count < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return .failed(errno)
            }
            if let newline = chunk[0..<count].firstIndex(of: 0x0A) {
                buffer.append(contentsOf: chunk[0..<newline])
                return buffer.count > maxBytes ? .tooLong : .line(buffer)
            }
            buffer.append(contentsOf: chunk[0..<count])
            if buffer.count > maxBytes { return .tooLong }
        }
    }

    /// Writes everything or reports why not. False on timeout or a closed peer.
    @discardableResult
    static func writeAll(fd: Int32, data: Data, deadline: ContinuousClock.Instant) -> Bool {
        var offset = 0
        while offset < data.count {
            switch wait(fd: fd, events: Int16(POLLOUT), deadline: deadline) {
            case .timeout, .failed: return false
            case .ready: break
            }
            let written = data.withUnsafeBytes { raw in
                write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
            }
            if written < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    static func deadline(after seconds: TimeInterval) -> ContinuousClock.Instant {
        ContinuousClock.now.advanced(by: .milliseconds(Int(min(max(0, seconds), 86_400) * 1000)))
    }
}
