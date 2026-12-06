import Foundation

/// A shutdown that has fired and whose follow-up may still put the Mac to sleep. Written to
/// `AgentWakePaths.shutdownPendingMarker` so a copy reopened by the follow-up helper knows.
public struct ShutdownPending: Codable, Equatable, Sendable {
    public var firedAt: Date
    /// The detached follow-up helper, once spawned.
    public var helper: HelperProcess?
    /// Wait of the follow-up before it puts the Mac to sleep.
    public var delay: TimeInterval
    /// Set when tier 1 could not reset SleepDisabled (`pmset sleepnow` obeys it).
    public var warning: String?

    public init(firedAt: Date, helper: HelperProcess? = nil, delay: TimeInterval = Tunables.shutdownFallbackDelay, warning: String? = nil) {
        self.firedAt = firedAt
        self.helper = helper
        self.delay = delay
        self.warning = warning
    }

    public var sleepAt: Date { firedAt.addingTimeInterval(delay) }

    /// A marker older than this at launch is stale: the follow-up is long over.
    public static let adoptionWindow: TimeInterval = 120
    /// How long an adopted or running pending state stays shown after the follow-up's deadline.
    public static let displayLinger: TimeInterval = 300

    public func secondsLeft(now: Date) -> Int {
        max(0, Int(sleepAt.timeIntervalSince(now).rounded(.up)))
    }

    /// "veille dans 42 s si le Mac est encore allumé", plus the tier 1 warning when there is one.
    public func detail(now: Date) -> String {
        var text = "veille dans \(secondsLeft(now: now)) s si le Mac est encore allumé"
        if let warning { text += " (\(warning))" }
        return text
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
