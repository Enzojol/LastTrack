import Foundation

/// A shutdown that has fired and whose follow-up may still put the Mac to sleep. Written to
/// `LastTrackPaths.shutdownPendingMarker` so a copy reopened by the follow-up helper knows.
public struct ShutdownPending: Codable, Equatable, Sendable {
    public var firedAt: Date
    /// The detached follow-up helper, once spawned.
    public var helper: HelperProcess?
    /// Wait of the follow-up before it puts the Mac to sleep.
    public var delay: TimeInterval
    /// Tier 1 could not reset SleepDisabled (`pmset sleepnow` obeys it).
    public var sleepDisabledResetFailed: Bool

    public init(
        firedAt: Date, helper: HelperProcess? = nil, delay: TimeInterval = Tunables.shutdownFallbackDelay,
        sleepDisabledResetFailed: Bool = false
    ) {
        self.firedAt = firedAt
        self.helper = helper
        self.delay = delay
        self.sleepDisabledResetFailed = sleepDisabledResetFailed
    }

    private enum CodingKeys: String, CodingKey {
        case firedAt, helper, delay, sleepDisabledResetFailed
        /// Written by earlier versions as a sentence; its presence meant the reset failed.
        case warning
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        firedAt = try c.decode(Date.self, forKey: .firedAt)
        helper = try c.decodeIfPresent(HelperProcess.self, forKey: .helper)
        delay = try c.decode(TimeInterval.self, forKey: .delay)
        sleepDisabledResetFailed = try c.decodeIfPresent(Bool.self, forKey: .sleepDisabledResetFailed)
            ?? (try c.decodeIfPresent(String.self, forKey: .warning) != nil)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(firedAt, forKey: .firedAt)
        try c.encodeIfPresent(helper, forKey: .helper)
        try c.encode(delay, forKey: .delay)
        try c.encode(sleepDisabledResetFailed, forKey: .sleepDisabledResetFailed)
    }

    public var sleepAt: Date { firedAt.addingTimeInterval(delay) }

    /// A marker older than this at launch is stale: the follow-up is long over.
    public static let adoptionWindow: TimeInterval = 120
    /// How long an adopted or running pending state stays shown after the follow-up's deadline.
    public static let displayLinger: TimeInterval = 300

    public func secondsLeft(now: Date) -> Int {
        max(0, Int(sleepAt.timeIntervalSince(now).rounded(.up)))
    }

    /// "sleeping in 42 s if the Mac is still on", plus the tier 1 warning when there is one.
    public func detail(now: Date) -> String {
        L10n.current.pendingSleepDetail(secondsLeft: secondsLeft(now: now), resetFailed: sleepDisabledResetFailed)
    }

    public static func read(from url: URL) -> ShutdownPending? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? ControlWire.makeDecoder().decode(ShutdownPending.self, from: data)
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try ControlWire.makeEncoder().encode(self).write(to: url, options: .atomic)
    }
}
