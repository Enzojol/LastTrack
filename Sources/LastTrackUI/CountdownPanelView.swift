import LastTrackCore
import SwiftUI

/// Content of the floating countdown panel (the window itself belongs to LastTrackApp).
///
/// The one moment the display turns amber: the seconds left in large seven-segment digits, a
/// sixty-step dot rule that drains beside them, the line under them, and a full-width aluminium
/// Cancel key calling `onCancel`. Always the graphite plate: it appears at night, unannounced,
/// and should not light the room more than it must.
public struct CountdownPanelView: View {
    public let secondsLeft: Int
    /// A dry run says so on the panel: nothing will really be shut down.
    public let simulation: Bool
    /// The end action's countdown (worded for shutdown or for sleep), or the follow-up of a fired
    /// shutdown that will put the Mac to sleep if it is still on.
    public let kind: CountdownKind
    /// After the shutdown fired and macOS did not go through with it.
    public var pending: Bool { kind == .pendingSleep }
    /// Title, spoken text and cancel label say sleep (the end action `sleep`, or the follow-up).
    private var saysSleep: Bool { kind.saysSleep }
    /// Seconds since the number last changed, for the afterglow of the digits and of the dot that
    /// left the rule; anything at or above 0.5 draws them settled.
    public let sinceChange: TimeInterval
    public let onCancel: @MainActor @Sendable () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let width: CGFloat = 420

    public init(
        secondsLeft: Int, simulation: Bool = false, pending: Bool = false, sinceChange: TimeInterval = 1,
        onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        self.init(
            secondsLeft: secondsLeft, simulation: simulation, kind: pending ? .pendingSleep : .endAction(.shutdown),
            sinceChange: sinceChange, onCancel: onCancel)
    }

    public init(
        secondsLeft: Int, simulation: Bool = false, kind: CountdownKind, sinceChange: TimeInterval = 1,
        onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        self.secondsLeft = secondsLeft
        self.simulation = simulation
        self.kind = kind
        self.sinceChange = sinceChange
        self.onCancel = onCancel
    }

    /// "Shutting down in 1 second", "Sleeping in 43 seconds".
    public static func spokenCountdown(secondsLeft: Int, pending: Bool) -> String {
        L10n.current.countdownSpoken(secondsLeft: secondsLeft, pending: pending)
    }

    private var legends: [PanelModel.Badge] {
        let end = kind == .endAction(.sleep)
            ? PanelModel.Badge(kind: .sleep, text: L10n.current.endActionSelectorLabel(.sleep), active: true, caution: true)
            : PanelModel.Badge(kind: .shutdown, text: L10n.current.rowShutdown, active: true, caution: true)
        var items = [
            end,
            PanelModel.Badge(kind: .agents, text: L10n.current.agentsSection, active: false, caution: true),
        ]
        if simulation { items.append(.init(kind: .dryRun, text: L10n.current.dryRunBadge, active: true, caution: true)) }
        return items
    }

    private var total: TimeInterval { pending ? Tunables.shutdownFallbackDelay : Tunables.countdownDuration }

    public var body: some View {
        let age = reduceMotion ? .infinity : sinceChange
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(legends, id: \.text) { item in
                        Legend(text: item.text, light: item.active ? 1 : 0, tube: .amber)
                    }
                }
                .accessibilityHidden(true)

                DisplayText(
                    text: L10n.current.countdownTitle(pending: saysSleep), size: 16, weight: 700, color: Palette.amberHot,
                    glowColor: Palette.amberGlow, blur: 6)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                    .accessibilityHidden(true)

                SegmentTime(
                    text: "\(secondsLeft) s", previous: "\(secondsLeft + 1) s", age: age, height: 72, unitSize: 46,
                    tube: .amber, digitGap: 9, unitGap: 12)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.spokenCountdown(secondsLeft: secondsLeft, pending: saysSleep))

                DrainRule(
                    lit: Motion.drainSteps(secondsLeft: secondsLeft, total: total),
                    leaving: Motion.drainSteps(secondsLeft: secondsLeft + 1, total: total), age: age)
                    .padding(.top, 2)

                DisplayText(
                    text: kind.subtitle(dryRun: simulation), size: 13, weight: 600,
                    color: Palette.amberDim, glowColor: Palette.amberGlow, blur: 4)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 18)
            .background(DisplayGlass(finish: .graphite, tube: .amber).equatable())

            Button(action: { onCancel() }) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x14171A)).frame(width: 13, height: 13)
                    Text(L10n.current.cancel)
                        .font(Typeface.label.font(size: 23, weight: 600))
                        .tracking(0.46)
                        .foregroundStyle(Color(hex: 0x14171A))
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(AluminiumKeyStyle(reduceMotion: reduceMotion))
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(L10n.current.countdownCancelAccessibility(pending: saysSleep))
            .padding(.top, 12)
        }
        .padding(12)
        .frame(width: Self.width)
        .background(Plate(finish: .graphite, increasedContrast: false).equatable())
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black, lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

/// The sixty-step dot rule: one step per second left; the step that just went out fades.
struct DrainRule: View {
    let lit: Int
    let leaving: Int
    let age: TimeInterval

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ghost = Tube.amber.ghost(contrast)
        Canvas { context, size in
            let gap: CGFloat = 2
            let width = (size.width - gap * 59) / 60
            var off = Path()
            var on = Path()
            var fading = Path()
            for index in 0..<60 {
                let cell = Path(roundedRect: CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: size.height), cornerRadius: 1)
                if index < lit {
                    on.addPath(cell)
                } else {
                    off.addPath(cell)
                    if index < leaving { fading.addPath(cell) }
                }
            }
            context.fill(off, with: .color(ghost))
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: Palette.amberGlow, radius: 2))
                layer.fill(on, with: .color(Palette.amber))
                let afterglow = Motion.phosphor(wasOn: true, isOn: false, age: age)
                if afterglow > 0.01 { layer.fill(fading, with: .color(Palette.amber.opacity(afterglow))) }
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

/// The full-width aluminium key: brushed face, a 4 pt edge under it, travels 3 pt when pressed.
struct AluminiumKeyStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label
            .background {
                ZStack {
                    shape.fill(LinearGradient(
                        stops: [.init(color: Color(hex: 0xF2F4F5), location: 0), .init(color: Color(hex: 0xC9CDD1), location: 0.5),
                                .init(color: Color(hex: 0xB1B6BB), location: 1)],
                        startPoint: .top, endPoint: .bottom))
                    Canvas { context, size in
                        var y: CGFloat = 0
                        while y < size.height {
                            context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.white.opacity(0.2)))
                            context.fill(Path(CGRect(x: 0, y: y + 1, width: size.width, height: 1)), with: .color(Color(hex: 0x28323C, opacity: 0.05)))
                            y += 4
                        }
                    }
                    .clipShape(shape)
                    shape.strokeBorder(
                        LinearGradient(
                            stops: [.init(color: .white, location: 0), .init(color: .clear, location: 0.06),
                                    .init(color: .clear, location: 0.9), .init(color: .black.opacity(0.18), location: 1)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1.5)
                }
                .background {
                    // The key's edge (0 4px 0 #5b6268), its shadow and the black rim.
                    shape.fill(Color(hex: 0x5B6268)).offset(y: pressed ? 1 : 4)
                    shape.fill(Color.black.opacity(0.55)).blur(radius: pressed ? 2 : 6).offset(y: pressed ? 2 : 8)
                    shape.stroke(Color.black, lineWidth: 2)
                }
            }
            .offset(y: pressed && !reduceMotion ? 3 : 0)
            .animation(nil, value: pressed)
    }
}
