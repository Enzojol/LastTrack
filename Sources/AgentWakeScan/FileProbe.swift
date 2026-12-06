import Darwin
import Foundation

/// The part of `stat(2)` the scanner needs.
struct FileStat: Equatable, Sendable {
    var size: Int64
    var inode: UInt64
    var modified: Date
    var created: Date
    var isRegularFile: Bool
    var isDirectory: Bool
}

enum FileProbe {
    static func info(_ path: String) -> FileStat? {
        var info = Darwin.stat()
        guard stat(path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        return FileStat(
            size: Int64(info.st_size),
            inode: UInt64(info.st_ino),
            modified: date(info.st_mtimespec),
            created: date(info.st_birthtimespec),
            isRegularFile: type == S_IFREG,
            isDirectory: type == S_IFDIR
        )
    }

    static func list(_ directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    enum Listing: Equatable {
        case entries([String])
        /// ENOENT: the folder does not exist, which is the same as empty.
        case missing
        /// Any other error (EACCES, ENOTDIR, ...): the folder exists but cannot be read.
        case failed(errno: Int32)

        var names: [String] {
            if case .entries(let names) = self { return names }
            return []
        }
    }

    /// Like `list`, but tells a missing folder from one that cannot be read.
    static func listing(_ directory: String) -> Listing {
        guard let stream = opendir(directory) else {
            return errno == ENOENT ? .missing : .failed(errno: errno)
        }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return .entries(names)
    }

    /// Reads a small whole file. Refuses anything that is not a regular file, so a FIFO or a
    /// socket dropped in the tree can never block a scan.
    static func readSmallFile(_ path: String, limit: Int64 = 1 << 20) -> Data? {
        guard let info = info(path), info.isRegularFile, info.size <= limit else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }
}

/// Streams the complete lines of a file between two offsets without loading the file.
enum LineReader {
    static let chunkSize = 256 * 1024

    struct Outcome {
        /// Offset just past the last complete line handed out or skipped. A trailing partial line
        /// (still being written) is not consumed, so the next read starts at its first byte.
        var consumed: Int64
        var bytesRead: Int
    }

    /// Calls `body` with each complete line (newline excluded) of at most `maxLineBytes`; longer
    /// lines are skipped without being buffered. `body` returns false to stop early.
    static func read(
        path: String, from start: Int64, to end: Int64, maxLineBytes: Int,
        _ body: (UnsafeRawBufferPointer) -> Bool
    ) -> Outcome? {
        guard start <= end else { return nil }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var pending: [UInt8] = []
        var skipping = false
        var offset = start
        var consumed = start
        var bytesRead = 0
        var stopped = false

        while offset < end, !stopped {
            let want = Int(min(Int64(chunkSize), end - offset))
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, want, off_t(offset)) }
            if count <= 0 { break }
            bytesRead += count
            buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var index = 0
                while index < count {
                    let cursor = base + index
                    let rest = count - index
                    guard let newline = memchr(cursor, 0x0A, rest) else {
                        if !skipping {
                            if pending.count + rest <= maxLineBytes {
                                pending.append(contentsOf: UnsafeRawBufferPointer(start: cursor, count: rest))
                            } else {
                                pending.removeAll(keepingCapacity: true)
                                skipping = true
                            }
                        }
                        index = count
                        break
                    }
                    let length = UnsafeRawPointer(newline) - cursor
                    var keepGoing = true
                    if !skipping {
                        if pending.isEmpty {
                            if length <= maxLineBytes {
                                keepGoing = body(UnsafeRawBufferPointer(start: cursor, count: length))
                            }
                        } else if pending.count + length <= maxLineBytes {
                            pending.append(contentsOf: UnsafeRawBufferPointer(start: cursor, count: length))
                            keepGoing = pending.withUnsafeBytes { body($0) }
                        }
                    }
                    pending.removeAll(keepingCapacity: true)
                    skipping = false
                    index += length + 1
                    consumed = offset + Int64(index)
                    if !keepGoing {
                        stopped = true
                        return
                    }
                }
            }
            offset += Int64(count)
        }
        return Outcome(consumed: consumed, bytesRead: bytesRead)
    }

    static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.count else { return false }
        return needle.withUnsafeBytes { n in
            memmem(base, line.count, n.baseAddress, needle.count) != nil
        }
    }
}
