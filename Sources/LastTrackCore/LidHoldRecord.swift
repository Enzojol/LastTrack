import Darwin
import Foundation

/// The lid-closed hold's continuous count, kept on disk while it runs (and once its time limit is
/// reached), so a relaunch after a crash cannot start the time limit over with the switch still on.
/// Removed when the hold ends and on a clean quit; ignored after a reboot, which breaks any hold.
public struct LidHoldRecord: Codable, Equatable, Sendable {
    /// Start of the continuous hold (`PolicyState.lidHoldSince`).
    public var since: Date
    /// The hold reached `Settings.lidHoldCapHours` (`LidAwakeState.releasedTimeLimit`).
    public var timeLimitReached: Bool
    /// When the Mac booted, at the time of writing.
    public var bootTime: Date?

    public init(since: Date, timeLimitReached: Bool, bootTime: Date?) {
        self.since = since
        self.timeLimitReached = timeLimitReached
        self.bootTime = bootTime
    }

    /// Written by this boot of the Mac (the boot time is whole seconds; a second of slack).
    public func isFromBoot(_ boot: Date?) -> Bool {
        guard let bootTime, let boot else { return false }
        return abs(bootTime.timeIntervalSince(boot)) < 1
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) -> LidHoldRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(LidHoldRecord.self, from: data)
    }
}

public enum SystemBoot {
    /// `kern.boottime`, readable by any user; nil if the call fails.
    public static func time() -> Date? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000)
    }
}
