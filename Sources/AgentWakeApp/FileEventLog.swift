import AgentWakeCore
import Foundation
import Synchronization

/// Appends one timestamped line per event to `~/Library/Logs/AgentWake/agentwake.log`
/// (`agentwake-dry-run.log` for a dry-run instance, see `AgentWakePaths.logFile`).
///
/// Callers pass English lines about state changes only; session names and transcript contents
/// never reach this file. The file is rotated once to `.1` when it passes `maxBytes`, at open and
/// while the app runs, so a long-lived install cannot fill the disk.
final class FileEventLog: EventLogging {
    let url: URL
    let maxBytes: UInt64
    private let echo: Bool

    private struct State {
        var handle: FileHandle?
        /// Size of the current file, counted from its size at open plus every write since.
        var size: UInt64 = 0
    }
    private let state = Mutex(State())

    init(url: URL, maxBytes: UInt64 = 2 << 20, echoToStandardError: Bool = false) {
        self.url = url
        self.maxBytes = maxBytes
        echo = echoToStandardError
    }

    func log(_ line: String) {
        let flat = line.replacingOccurrences(of: "\n", with: " ")
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
        let data = Data("\(stamp) \(flat)\n".utf8)
        state.withLock { state in
            if state.handle == nil { open(&state) }
            guard let file = state.handle else { return }
            do {
                state.size = try file.seekToEnd()
                try file.write(contentsOf: data)
                state.size += UInt64(data.count)
            } catch {
                state.handle = nil
                return
            }
            if state.size > maxBytes { rotate(&state) }
        }
        if echo { FileHandle.standardError.write(data) }
    }

    func close() {
        state.withLock { state in
            try? state.handle?.close()
            state.handle = nil
        }
    }

    /// Caller holds the lock. The handle is closed before the move: an open descriptor follows the
    /// renamed file and would keep writing into `.1`.
    private func rotate(_ state: inout State) {
        try? state.handle?.close()
        state.handle = nil
        moveToRotated()
        open(&state)
    }

    private func moveToRotated() {
        let manager = FileManager.default
        let path = url.path(percentEncoded: false)
        let rotated = path + ".1"
        try? manager.removeItem(atPath: rotated)
        try? manager.moveItem(atPath: path, toPath: rotated)
    }

    /// Caller holds the lock.
    private func open(_ state: inout State) {
        let manager = FileManager.default
        let path = url.path(percentEncoded: false)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: path))?[.size] as? UInt64, size > maxBytes {
            moveToRotated()
        }
        if !manager.fileExists(atPath: path) {
            manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        state.handle = try? FileHandle(forWritingTo: url)
        state.size = (try? state.handle?.seekToEnd()) ?? 0
    }
}
