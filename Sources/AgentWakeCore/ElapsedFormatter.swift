import Foundation

/// Short durations shown with monospaced digits. The same in every language: "45 s", "12 min",
/// "1 h 04" read the same in English and French, and the owner asked to keep them.
public enum ElapsedFormatter {
    /// Ticking elapsed time, truncated: "45 s", "12 min", "1 h 04". Negative input shows "0 s".
    public static func string(seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        if total < 60 { return "\(total) s" }
        if total < 3600 { return "\(total / 60) min" }
        let minutes = (total % 3600) / 60
        return "\(total / 3600) h \(minutes < 10 ? "0" : "")\(minutes)"
    }

    public static func string(from start: Date, to now: Date) -> String {
        string(seconds: now.timeIntervalSince(start))
    }

    /// Exact setting durations: "45 s", "2 min", "1 min 30", "1 h 04". Used for the grace period.
    public static func duration(seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        if total < 60 || total >= 3600 { return string(seconds: TimeInterval(total)) }
        let rest = total % 60
        if rest == 0 { return "\(total / 60) min" }
        return "\(total / 60) min \(rest < 10 ? "0" : "")\(rest)"
    }
}
