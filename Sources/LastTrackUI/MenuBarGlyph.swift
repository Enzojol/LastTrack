import AppKit
import LastTrackCore
import SwiftUI

/// The menu-bar glyph, after the board: one 18 pt template image, a display window with level
/// bars. The bars lie flat when nobody works and stand up while agents work; a session waiting for
/// you shows pause bars; a closed-lid slab sits under the window while the lid switch holds the
/// Mac awake; a power ring bites into the corner when the shutdown is armed; during the countdown
/// the window fills in. macOS tints it for light and dark menu bars.
public enum MenuBarGlyph: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case flat
        /// Heights of the three bars, 1 to 4 steps.
        case bars([Int])
        case pause
    }

    case idle
    case working(levels: [Int])
    case waiting
    case lidHeld(Content)
    case armed(Content)
    case countdown

    /// The still pose of the three bars, from the board.
    public static let stillLevels = [2, 4, 3]

    /// Priority as `BarItemState`: countdown, armed, lid held, working, waiting, idle. `frame`
    /// picks the bars' pose while agents work (see `BarLabel` for when a new pose is drawn).
    public init(state: PopoverState, frame: Int?) {
        let levels = frame.map(Self.levels(frame:)) ?? Self.stillLevels
        let content: Content = state.agentCount > 0 ? .bars(levels) : (state.waiting.isEmpty ? .flat : .pause)
        if state.countdownSecondsLeft != nil || state.pendingSleepSecondsLeft != nil {
            self = .countdown
        } else if state.shutdown.switchIsOn {
            self = .armed(content)
        } else if state.lidAwake == .holding {
            self = .lidHeld(content)
        } else if state.agentCount > 0 {
            self = .working(levels: levels)
        } else if !state.waiting.isEmpty {
            self = .waiting
        } else {
            self = .idle
        }
    }

    /// Bar heights for a frame: a short loop, so a second-by-second glyph never repeats too soon.
    static func levels(frame: Int) -> [Int] {
        let poses = [[2, 4, 3], [3, 2, 4], [4, 3, 2], [2, 3, 4], [3, 4, 2], [4, 2, 3], [3, 3, 4], [2, 4, 2]]
        return poses[((frame % poses.count) + poses.count) % poses.count]
    }

    // MARK: Drawing

    /// The template image, 18 x 18 pt, black on clear.
    @MainActor
    public func image() -> NSImage {
        let glyph = self
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            glyph.draw(in: context)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = nil
        return image
    }

    /// Draws in an 18 x 18 top-left-origin context.
    func draw(in context: CGContext) {
        context.setFillColor(NSColor.black.cgColor)
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineWidth(1.5)
        context.setLineCap(.round)

        switch self {
        case .idle:
            window(context, y: 3.75, content: .flat)
        case .working(let levels):
            window(context, y: 3.75, content: .bars(levels))
        case .waiting:
            window(context, y: 3.75, content: .pause)
        case .lidHeld(let content):
            window(context, y: 1.75, content: content)
            context.addPath(CGPath(roundedRect: CGRect(x: 0.75, y: 13.6, width: 16.5, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
            context.fillPath()
        case .armed(let content):
            context.saveGState()
            knockOutRing(context)
            window(context, y: 2.75, content: content)
            context.restoreGState()
            powerRing(context)
        case .countdown:
            context.saveGState()
            knockOutRing(context)
            // The window filled in, the countdown's draining rule cut out of the fill.
            let frame = CGRect(x: 1, y: 2, width: 16, height: 11)
            let path = CGMutablePath()
            path.addRoundedRect(in: frame, cornerWidth: 2.9, cornerHeight: 2.9)
            path.addRoundedRect(in: CGRect(x: 3.8, y: 6.7, width: 6.4, height: 1.8), cornerWidth: 0.6, cornerHeight: 0.6)
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
            powerRing(context)
        }
    }

    /// The display window: a rounded frame, 14.5 x 9.5 at `y`, and what it shows.
    private func window(_ context: CGContext, y: CGFloat, content: Content) {
        context.addPath(CGPath(roundedRect: CGRect(x: 1.75, y: y, width: 14.5, height: 9.5), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil))
        context.strokePath()
        let baseline = y + 7.95  // bottom of the bars, 1.8 pt above the frame's inner edge
        switch content {
        case .flat:
            context.addPath(CGPath(roundedRect: CGRect(x: 4.6, y: baseline - 2.1, width: 8.8, height: 1.5), cornerWidth: 0.5, cornerHeight: 0.5, transform: nil))
        case .bars(let levels):
            for bar in Self.barRects(levels: levels, baseline: baseline) {
                context.addPath(CGPath(roundedRect: bar, cornerWidth: 0.4, cornerHeight: 0.4, transform: nil))
            }
        case .pause:
            for x in [6.0, 10.0] {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: baseline - 5.3, width: 2, height: 5.3), cornerWidth: 0.4, cornerHeight: 0.4, transform: nil))
            }
        }
        context.fillPath()
    }

    /// Three bars 2 pt wide; a level step is about 1.3 pt, level 4 is the board's tallest bar.
    static func barRects(levels: [Int], baseline: CGFloat) -> [CGRect] {
        zip([4.6, 8.0, 11.4], levels).map { x, level in
            let height = 1.5 + CGFloat(max(1, min(4, level)) - 1) * 1.33
            return CGRect(x: x, y: baseline - height, width: 2, height: height)
        }
    }

    /// Clears the circle the power ring sits in, so the ring is knocked out of the frame.
    private func knockOutRing(_ context: CGContext) {
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: 18, height: 18))
        path.addEllipse(in: CGRect(x: 13.6 - 5, y: 13.1 - 5, width: 10, height: 10))
        context.addPath(path)
        context.clip(using: .evenOdd)
    }

    private func powerRing(_ context: CGContext) {
        // SVG: M11.3 11.3 a3.6 3.6 0 1 0 4.6 0, and the stem M13.6 10.2 v3.
        // Half a point higher than the board, so the ring's stroke stays inside the 18 pt box.
        let center = CGPoint(x: 13.6, y: 13.57)
        let radius: CGFloat = 3.6
        let start = atan2(10.8 - center.y, 11.3 - center.x)
        let end = atan2(10.8 - center.y, 15.9 - center.x)
        context.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        context.strokePath()
        context.move(to: CGPoint(x: 13.6, y: 9.7))
        context.addLine(to: CGPoint(x: 13.6, y: 12.7))
        context.strokePath()
    }
}

/// The menu-bar item label: the glyph, and the agent count in system text while agents work.
///
/// No timer of its own: a menu-bar label is drawn from a `Text` and an `Image`, and SwiftUI redraws
/// it only when the store publishes a state that differs from the last one (on its 2 s tick, or
/// after a switch changes). While agents work, each redraw takes the bars' pose for the current
/// second, so the bars change no more often than the store publishes, can stay still for long
/// stretches while nothing else changes, and never move while nobody works or with Reduce Motion.
public struct BarLabel: View {
    public let state: PopoverState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionClock) private var clock

    public init(state: PopoverState) {
        self.state = state
    }

    private var spoken: String {
        L10n.current.barAccessibility(symbol: state.bar.symbol, count: state.bar.count)
    }

    /// The pose for this redraw, nil for the still pose.
    var frame: Int? {
        guard MotionSchedule.menuBarInterval(state, reduceMotion: reduceMotion) != nil else { return nil }
        return Int((clock.frozen ?? Date()).timeIntervalSinceReferenceDate.rounded(.down))
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: MenuBarGlyph(state: state, frame: frame).image())
            if let count = state.bar.count {
                Text(String(count))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}
