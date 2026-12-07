import LastTrackCore
import SwiftUI

/// Content of the floating countdown alert (the window itself belongs to LastTrackApp).
///
/// One glass surface that the view draws itself, since nothing behind a borderless window draws it
/// for us: the end action's symbol and title, the seconds left as one large numeral, a thin bar
/// that drains, the line under it, and a full-width Cancel calling `onCancel`. Always dark: the
/// alert appears at night, unannounced, and should not light the room more than it must. The
/// surface sits inside a transparent margin that holds its soft shadow.
public struct CountdownPanelView: View {
    public let secondsLeft: Int
    /// A dry run says so on the alert: nothing will really be shut down.
    public let simulation: Bool
    /// The end action's countdown (worded for shutdown or for sleep), or the follow-up of a fired
    /// shutdown that will put the Mac to sleep if it is still on.
    public let kind: CountdownKind
    /// After the shutdown fired and macOS did not go through with it.
    public var pending: Bool { kind == .pendingSleep }
    /// Title, spoken text and cancel label say sleep (the end action `sleep`, or the follow-up).
    private var saysSleep: Bool { kind.saysSleep }
    /// Seconds since the number last changed: the bar shows what is left at that instant, between
    /// two ticks of a second.
    public let sinceChange: TimeInterval
    public let onCancel: @MainActor @Sendable () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The width of the window that holds the alert: the surface and its transparent margin.
    public static var width: CGFloat { Metrics.alertWidth + 2 * Metrics.alertMargin }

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

    private var total: TimeInterval { pending ? Tunables.shutdownFallbackDelay : Tunables.countdownDuration }

    /// What is left of the countdown, from 1 down to 0.
    private var fraction: Double {
        Motion.countdownFraction(secondsLeft: Double(secondsLeft) - sinceChange, total: total)
    }

    private var surface: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.alertRadius, style: .continuous)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Text("\(secondsLeft)")
                .font(.countdownNumeral)
                .foregroundStyle(.primary)
                .contentTransition(.numericText(countsDown: true))
                .animation(reduceMotion ? nil : .snappy, value: secondsLeft)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spokenCountdown(secondsLeft: secondsLeft, pending: saysSleep))

            drainBar

            Text(kind.subtitle(dryRun: simulation))
                .font(.alertSubtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)

            Button(action: { onCancel() }) {
                Text(L10n.current.cancel)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tone.onFill)
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true, tint: Tone.cautionFill)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(L10n.current.countdownCancelAccessibility(pending: saysSleep))
            .padding(.top, 20)
        }
        .padding(Metrics.alertPadding)
        .frame(width: Metrics.alertWidth)
        .glassSurface(in: surface)
        .background { shadow }
        .padding(Metrics.alertMargin)
        .environment(\.colorScheme, .dark)
    }

    /// The end action's symbol and title, and the dry-run badge when nothing will really happen.
    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: saysSleep ? "moon.fill" : "power")
                .foregroundStyle(Tone.caution)
            Text(L10n.current.countdownTitle(pending: saysSleep))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if simulation {
                BadgeCapsule(symbol: "testtube.2", text: L10n.current.rowDryRun, caution: true)
            }
        }
        .font(.panelHeadline)
        .accessibilityHidden(true)
    }

    /// A thin orange bar that empties from the right as the seconds go. It glides over the second
    /// between two ticks toward the value due at the next one, so bar and numeral agree; with
    /// Reduce Motion it steps with the numeral.
    private var drainBar: some View {
        DrainBar(
            now: fraction,
            next: Self.drainTarget(secondsLeft: secondsLeft, total: total, glides: !reduceMotion),
            glides: !reduceMotion)
            .frame(height: 4)
            .accessibilityHidden(true)
    }

    /// What the drain bar heads for during the second that starts now: the fraction due at the
    /// next tick when it glides, the fraction of this second when it steps.
    static func drainTarget(secondsLeft: Int, total: TimeInterval, glides: Bool) -> Double {
        Motion.countdownFraction(secondsLeft: Double(secondsLeft) - (glides ? MotionSchedule.tickInterval : 0), total: total)
    }

    /// The soft shadow under the surface, drawn here because a clear borderless window draws a
    /// hairline box instead of one. The surface's own area is cut out, so the shadow never shows
    /// through the glass.
    private var shadow: some View {
        surface
            .fill(.black)
            .shadow(color: .black.opacity(0.4), radius: Metrics.alertShadowRadius, y: Metrics.alertShadowOffset)
            .mask {
                ZStack {
                    Rectangle().padding(-Metrics.alertMargin)
                    surface.blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .accessibilityHidden(true)
    }
}

/// The track and the orange fill of the drain bar. The fill starts each second at `now` and, when
/// it glides, moves in a straight line to `next` over one tick.
private struct DrainBar: View {
    let now: Double
    let next: Double
    let glides: Bool

    /// What the fill is drawn at; nil until the bar appears, so the first frame shows `now`. A
    /// still render always shows `now`.
    @State private var level: Double?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Tone.quietFill(opaque: reduceTransparency))
                Capsule().fill(Tone.caution)
                    .frame(width: geometry.size.width * (staticRender ? now : level ?? now))
            }
        }
        .onAppear(perform: head)
        .onChange(of: next) { head() }
    }

    private func head() {
        if glides {
            withAnimation(.linear(duration: MotionSchedule.tickInterval)) { level = next }
        } else {
            level = next
        }
    }
}
