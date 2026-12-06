import LastTrackCore
import SwiftUI

/// The top of the panel: the headline with the activity bars beside it, the line under it while
/// waiting sessions hold the Mac, then the badges of what is on.
struct PanelHeader: View {
    let state: PopoverState
    let model: PanelModel
    /// The panel is on screen: the activity bars may move.
    let visible: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var badges: [PanelModel.Badge] {
        // The headline already counts the agents.
        model.badges.filter { $0.active && $0.kind != .agents }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 12) {
                    Text(model.headline)
                        .font(.panelHeadline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityLabel(state.headline)
                    Spacer(minLength: 0)
                    ClockReader(interval: MotionSchedule.levelsInterval(state, visible: visible, reduceMotion: reduceMotion)) { now in
                        ActivityBars(working: state.agentCount > 0, now: now)
                    }
                }
                if let subline = model.subline {
                    // VoiceOver hears it with the headline.
                    Text(subline)
                        .font(.panelSubline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
            if !badges.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(badges, id: \.kind) { badge in
                        badgeView(badge)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func badgeView(_ badge: PanelModel.Badge) -> some View {
        let capsule = BadgeCapsule(
            symbol: Self.symbol(badge.kind), text: Self.word(badge), detail: badge.detail, caution: badge.caution)
        if badge.kind == .manualHold, let spoken = model.manualHoldAccessibility {
            // The switches already say what the other badges show; the manual hold has no switch,
            // so its badge speaks.
            capsule
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        } else {
            capsule.accessibilityHidden(true)
        }
    }

    static func symbol(_ kind: PanelModel.Badge.Kind) -> String {
        switch kind {
        case .agents: "person.2.fill"
        case .lidHold: "laptopcomputer"
        case .shutdown: "power"
        case .sleep: "moon.fill"
        case .manualHold: "cup.and.saucer.fill"
        case .dryRun: "testtube.2"
        }
    }

    /// The badge's word in sentence case: the sleep and dry-run badges take the words the app uses
    /// for those states in running text, since the model's words for them are the selector's
    /// capitals.
    static func word(_ badge: PanelModel.Badge) -> String {
        switch badge.kind {
        case .sleep: L10n.current.rowEndActionSleep
        case .dryRun: L10n.current.rowDryRun
        case .agents, .lidHold, .shutdown, .manualHold: badge.text
        }
    }
}

/// Five small bars in the label colour, the panel's echo of the menu-bar glyph: they step while
/// agents work and lie low and still otherwise. Still, in a fixed pose, with Reduce Motion.
struct ActivityBars: View {
    let working: Bool
    let now: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let count = 5
    static let barWidth: CGFloat = 3
    static let gap: CGFloat = 2.5
    static let height: CGFloat = 14
    /// The height of a bar at rest, and of the lowest step.
    static let rest: CGFloat = 3

    private var levels: [Int] {
        guard working else { return Array(repeating: 0, count: Self.count) }
        if reduceMotion { return Array(Motion.stillLevels.prefix(Self.count)) }
        return Motion.levels(count: Self.count, now: now)
    }

    /// Level 0 is at rest; levels 1 to 8 share the rest of the height.
    private static func barHeight(_ level: Int) -> CGFloat {
        rest + (height - rest) * CGFloat(min(8, max(0, level))) / 8
    }

    var body: some View {
        let levels = levels
        HStack(alignment: .bottom, spacing: Self.gap) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .frame(width: Self.barWidth, height: Self.barHeight(levels[index]))
            }
        }
        .frame(height: Self.height, alignment: .bottom)
        .foregroundStyle(working ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        .animation(reduceMotion ? nil : .snappy(duration: 0.12), value: levels)
        .accessibilityHidden(true)
    }
}
