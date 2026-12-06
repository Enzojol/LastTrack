import AgentWakeCore
import Foundation
import Synchronization

/// Appends one timestamped line per event to `~/Library/Logs/AgentWake/agentwake.log`.
///
/// Callers pass English lines about state changes only; session names and transcript contents
/// never reach this file. The file is rotated once to `.1` when it passes `maxBytes` at open,
/// so a long-lived install cannot fill the disk.
final class FileEventLog: EventLogging {
    let url: URL
    let maxBytes: UInt64
    private let echo: Bool
    private let handle = Mutex<FileHandle?>(nil)

    init(url: URL, maxBytes: UInt64 = 2 << 20, echoToStandardError: Bool = false) {
        self.url = url
        self.maxBytes = maxBytes
        echo = echoToStandardError
    }

    func log(_ line: String) {
        let flat = line.replacingOccurrences(of: "\n", with: " ")
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
        let data = Data("\(stamp) \(flat)\n".utf8)
        handle.withLock { handle in
            if handle == nil { handle = open() }
            guard let file = handle else { return }
            do {
                try file.seekToEnd()
                try file.write(contentsOf: data)
            } catch {
                handle = nil
            }
        }
        if echo { FileHandle.standardError.write(data) }
    }

    func close() {
        handle.withLock { handle in
            try? handle?.close()
            handle = nil
        }
    }

    private func open() -> FileHandle? {
        let manager = FileManager.default
        let path = url.path(percentEncoded: false)
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: path))?[.size] as? UInt64, size > maxBytes {
            let rotated = path + ".1"
            try? manager.removeItem(atPath: rotated)
            try? manager.moveItem(atPath: path, toPath: rotated)
        }
        if !manager.fileExists(atPath: path) {
            manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        return try? FileHandle(forWritingTo: url)
    }
}
