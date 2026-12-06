import Foundation
import LastTrackCore
import SwiftUI

/// Where every animated view reads the time.
///
/// Live, the views read it from a `TimelineView` that exists only while something needs to move
/// (see `MotionSchedule`). Frozen, every view draws the given instant, so any frame can be
/// rendered off screen and compared (`PreviewRenderer`, the tests).
public struct MotionClock: Equatable, Sendable {
    /// nil when live.
    public var frozen: Date?

    public static let live = MotionClock(frozen: nil)
    public static func frozen(at date: Date) -> MotionClock { MotionClock(frozen: date) }
}

extension EnvironmentValues {
    @Entry public var motionClock = MotionClock.live
}

/// When the views may run a timeline. Idle cost matters for an app meant to sit through a night
/// unattended: no timeline runs while nobody is listed, and nothing runs while the panel is closed
/// except the menu-bar glyph, at one frame a second at most.
public enum MotionSchedule {
    /// The times on the panel change once a second.
    public static let tickInterval: TimeInterval = 1
    /// The activity bars step seven times a second.
    public static let levelsStep: TimeInterval = 1.0 / 7

    /// The tick of the times on the panel: once a second while the panel is on screen and someone
    /// is listed, nil (no timeline) otherwise. Reduce Motion changes nothing here: a time that
    /// counts is information, not motion.
    public static func popoverInterval(_ state: PopoverState, visible: Bool, reduceMotion: Bool) -> TimeInterval? {
        guard visible, !state.isEmpty else { return nil }
        return tickInterval
    }

    /// The step of the panel's activity bars: seven times a second while the panel is on screen,
    /// agents work and Reduce Motion is off; nil, still bars, otherwise.
    public static func levelsInterval(_ state: PopoverState, visible: Bool, reduceMotion: Bool) -> TimeInterval? {
        guard visible, state.agentCount > 0, !reduceMotion else { return nil }
        return levelsStep
    }

    /// The step of the menu-bar glyph's poses while agents work: one pose per second of the clock.
    /// It is not a timer: the glyph takes the pose of the current second only when the store
    /// redraws it, which happens only when the published state changed. Nil, a still glyph, while
    /// nobody works and with Reduce Motion.
    public static func menuBarInterval(_ state: PopoverState, reduceMotion: Bool) -> TimeInterval? {
        state.agentCount > 0 && !reduceMotion ? 1 : nil
    }
}

/// The moves of the board's motion section, as pure functions of time, so a frame is a value.
enum Motion {
    // MARK: Phosphor

    /// A segment lights in 30 ms and fades out in 500 ms (ease-out), as a phosphor does.
    static let lightIn: TimeInterval = 0.03
    static let fadeOut: TimeInterval = 0.5

    /// Brightness of a segment that changed `age` seconds ago, from `wasOn` to `isOn`.
    static func phosphor(wasOn: Bool, isOn: Bool, age: TimeInterval) -> Double {
        switch (wasOn, isOn) {
        case (true, true): return 1
        case (false, false): return 0
        case (false, true): return age >= lightIn ? 1 : max(0, age / lightIn)
        case (true, false):
            guard age < fadeOut else { return 0 }
            let t = max(0, age / fadeOut)
            return (1 - t) * (1 - t)  // ease-out
        }
    }

    /// The elapsed string `since` shows at `now`, the one it showed just before its last change,
    /// and how long ago that change was. Strings change on whole seconds only.
    static func elapsedChange(since: Date, now: Date) -> (current: String, previous: String?, age: TimeInterval) {
        let elapsed = max(0, now.timeIntervalSince(since))
        let current = ElapsedFormatter.string(seconds: elapsed)
        let boundary = elapsed.rounded(.down)
        guard boundary >= 1 else { return (current, nil, .infinity) }
        let previous = ElapsedFormatter.string(seconds: boundary - 0.5)
        return previous == current ? (current, nil, .infinity) : (current, previous, elapsed - boundary)
    }

    // MARK: Level bars

    /// The still pose of the bars (Reduce Motion, frozen renders without a clock), from the board.
    static let stillLevels = [5, 8, 6, 3, 7, 4, 8, 5, 6]

    /// Levels (1 to 8 dot rows) of `count` columns at `now`, stepping 7 times a second. A
    /// deterministic walk: the same instant always gives the same bars.
    static func levels(count: Int, now: Date, rate: Double = 7) -> [Int] {
        let step = Int64((now.timeIntervalSinceReferenceDate * rate).rounded(.down))
        return (0..<count).map { column in
            // Two hashed values per column, smoothed so a column moves a couple of rows at a time.
            let a = noise(step, column)
            let b = noise(step - 1, column)
            let c = noise(step - 2, column)
            let value = (a * 0.5 + b * 0.3 + c * 0.2) * 8
            return min(8, max(1, Int(value.rounded(.up))))
        }
    }

    private static func noise(_ step: Int64, _ column: Int) -> Double {
        var x = UInt64(bitPattern: step) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(column + 1) &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 31
        x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 29
        return Double(x % 10_000) / 10_000
    }

    // MARK: Pause, switch, lamp, arrival, countdown

    /// A waiting session's pause bars breathe: full, down to 35 %, back, over 2.6 s.
    static func breathe(now: Date) -> Double {
        let phase = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
        return 0.675 + 0.325 * cos(2 * .pi * phase)
    }

    /// The knob travels in 180 ms with a small overshoot: CSS cubic-bezier(.3, 1.5, .5, 1).
    static let knobTravel: TimeInterval = 0.18

    /// Fraction of the way from the old position to the new one, `age` seconds after the throw.
    static func knobProgress(age: TimeInterval) -> Double {
        guard age < knobTravel else { return 1 }
        return cubicBezier(0.3, 1.5, 0.5, 1, x: max(0, age / knobTravel))
    }

    /// Lamps and legends warm up like a tube when they light: a quick double flicker over 0.6 s
    /// (the board's `warm` keyframes, stepped), and fade out in 0.4 s when they go dark.
    static let warmUp: TimeInterval = 0.6
    static let coolDown: TimeInterval = 0.4

    static func lamp(isOn: Bool, age: TimeInterval) -> Double {
        if isOn {
            guard age < warmUp else { return 1 }
            let p = age / warmUp
            if p < 0.25 { return 0.25 }
            if p < 0.45 { return 1 }
            if p < 0.65 { return 0.4 }
            return 1
        }
        guard age < coolDown else { return 0 }
        return 1 - age / coolDown
    }

    /// A new agent's row warms up the same way.
    static func arrival(age: TimeInterval) -> Double { lamp(isOn: true, age: age) }

    /// Lit steps of the countdown's sixty-step rule, for a countdown `total` seconds long: one
    /// step a second for the 60 s shutdown countdown, proportionally for the 90 s wait before the
    /// sleep follow-up.
    static func drainSteps(secondsLeft: Int, total: TimeInterval = Tunables.countdownDuration) -> Int {
        guard total > 0 else { return 0 }
        let steps = (Double(max(0, secondsLeft)) * 60 / total).rounded(.up)
        return min(60, Int(steps))
    }

    /// What is left of a countdown `total` seconds long with `secondsLeft` to go, from 1 at the
    /// start down to 0, for the alert's progress bar.
    static func countdownFraction(secondsLeft: TimeInterval, total: TimeInterval = Tunables.countdownDuration) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, secondsLeft / total))
    }

    /// Time to settle after a change, for the transient timelines of the switches.
    static let settle: TimeInterval = 0.65

    /// Solves a CSS cubic-bezier timing function for `x` in 0...1.
    static func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, x: Double) -> Double {
        func bezier(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
        }
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<30 {
            t = (low + high) / 2
            if bezier(t, x1, x2) < x { low = t } else { high = t }
        }
        return bezier(t, y1, y2)
    }
}

/// Runs `content` with the current time: a frozen clock's instant, a live timeline while
/// `interval` is set, or the time of the last redraw (no timer) when it is nil.
struct ClockReader<Content: View>: View {
    let interval: TimeInterval?
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.motionClock) private var clock

    var body: some View {
        if let frozen = clock.frozen {
            content(frozen)
        } else if let interval {
            TimelineView(.periodic(from: .now, by: interval)) { context in content(context.date) }
        } else {
            content(Date())
        }
    }
}

/// A short-lived timeline for a transition: an animation timeline while `running`, the settled
/// state (`Date.distantFuture`) otherwise. Nothing ticks once the transition is over.
struct TransientClock<Content: View>: View {
    let running: Bool
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.motionClock) private var clock

    var body: some View {
        if let frozen = clock.frozen {
            content(frozen)
        } else if running {
            TimelineView(.animation) { context in content(context.date) }
        } else {
            content(.distantFuture)
        }
    }
}
