import AgentWakeCore
import SwiftUI

/// Callbacks from the views to the app. The views never act on their own.
public struct PopoverActions: Sendable {
    /// Shutdown switch moved: true arms, false disarms (also cancels a countdown).
    public var setShutdownArmed: @MainActor @Sendable (Bool) -> Void
    /// Lid-awake switch moved.
    public var setLidAwake: @MainActor @Sendable (Bool) -> Void
    /// Tap on "autorisation requise" or "réinstaller l’autorisation": run the install prompt.
    public var requestPermission: @MainActor @Sendable () -> Void
    /// Tap on "Remettre la veille" (SleepDisabled stuck at 1): run the prompt that resets it.
    public var resetSleep: @MainActor @Sendable () -> Void
    /// "Annuler" in the countdown panel.
    public var cancelCountdown: @MainActor @Sendable () -> Void
    /// "Lancer au démarrage" toggled.
    public var setLaunchAtLogin: @MainActor @Sendable (Bool) -> Void
    /// "Empêcher la veille pendant le travail" toggled.
    public var setKeepAwakeWhileWorking: @MainActor @Sendable (Bool) -> Void
    /// "Quitter".
    public var quit: @MainActor @Sendable () -> Void

    public init(
        setShutdownArmed: @escaping @MainActor @Sendable (Bool) -> Void,
        setLidAwake: @escaping @MainActor @Sendable (Bool) -> Void,
        requestPermission: @escaping @MainActor @Sendable () -> Void,
        cancelCountdown: @escaping @MainActor @Sendable () -> Void,
        setLaunchAtLogin: @escaping @MainActor @Sendable (Bool) -> Void,
        setKeepAwakeWhileWorking: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
        resetSleep: @escaping @MainActor @Sendable () -> Void = {},
        quit: @escaping @MainActor @Sendable () -> Void
    ) {
        self.resetSleep = resetSleep
        self.setKeepAwakeWhileWorking = setKeepAwakeWhileWorking
        self.setShutdownArmed = setShutdownArmed
        self.setLidAwake = setLidAwake
        self.requestPermission = requestPermission
        self.cancelCountdown = cancelCountdown
        self.setLaunchAtLogin = setLaunchAtLogin
        self.quit = quit
    }

    /// Does nothing; for previews and rendering.
    public static let noop = PopoverActions(
        setShutdownArmed: { _ in }, setLidAwake: { _ in }, requestPermission: {}, cancelCountdown: {},
        setLaunchAtLogin: { _ in }, quit: {})
}

/// The `MenuBarExtra` window content, 320 pt wide.
///
/// Owner of AgentWakeUI must make it draw SPEC.md "Interface" from `state` only:
/// `state.headline`; the list of `state.sessions` (name, elapsed since `since`, children indented,
/// `hiddenChildrenLabel` row) and `state.waiting` (muted, `PopoverState.WaitingRow.detail`), max
/// about 360 pt then scroll, elapsed ticking every second with `TimelineView` and
/// `ElapsedFormatter`, monospaced tabular digits; the two large custom slider switches titled
/// `Wording.shutdownSwitchTitle` / `Wording.lidAwakeSwitchTitle` with `state.shutdownDetail` /
/// `state.lidAwake.detail` under them (tapping `.needsPermission` calls `requestPermission`);
/// `state.controlSocketProblem` above the footer when set; the footer with `state.idleSleepLine` when set, `state.power.frenchSummary` and a menu
/// (`Wording.keepAwakeWhileWorking`, `Wording.launchAtLogin`, `Wording.quit`).
/// Look: night-shift time clock, native macOS 26 material, one sodium-amber accent on dark,
/// small stamped uppercase section labels (`Wording.*Section`).
public struct PopoverView: View {
    public let state: PopoverState
    public let actions: PopoverActions

    public init(state: PopoverState, actions: PopoverActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StatusHeader(state: state)
                .padding(.bottom, state.isEmpty ? 14 : 12)

            if !state.isEmpty {
                AgentList(state: state)
                    .padding(.bottom, 14)
            }

            SectionLabel(title: Wording.switchesSection, stamp: state.dryRun ? Wording.dryRunBadge : nil)
                .padding(.bottom, 4)
            SwitchesSection(state: state, actions: actions)

            if let problem = state.controlSocketProblem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            Rectangle().fill(Palette.hairline).frame(height: 1)
                .padding(.top, 10)
            FooterBar(state: state, actions: actions)
                .padding(.top, 9)
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 11)
        .frame(width: 320)
        .background(Backdrop())
        .preferredColorScheme(.dark)
        .tint(Palette.amber)
    }
}

/// The menu-bar item label.
///
/// A template SF Symbol, distinct per `state.symbol`, and the count next to it in monospaced
/// digits while agents work.
public struct BarLabel: View {
    public let state: BarItemState

    public init(state: BarItemState) {
        self.state = state
    }

    private var symbolName: String {
        switch state.symbol {
        case .idle: "moon.zzz"
        case .working: "bolt.fill"
        case .shutdownArmed: "power"
        case .heldAwake: "eye.fill"
        }
    }

    private var spoken: String {
        let meaning: String
        switch state.symbol {
        case .idle: meaning = "personne au travail"
        case .working: meaning = "agents au travail"
        case .shutdownArmed: meaning = "extinction armée"
        case .heldAwake: meaning = "reste éveillé capot fermé"
        }
        guard let count = state.count else { return "AgentWake, \(meaning)" }
        return "AgentWake, \(count) \(Wording.plural(count, "agent")), \(meaning)"
    }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
            if let count = state.count {
                Text(String(count))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// Content of the floating countdown panel (the window itself belongs to AgentWakeApp).
///
/// The seconds left, very large, and a large `Wording.cancel` button calling `onCancel`, in the
/// same look as the popover.
public struct CountdownPanelView: View {
    public let secondsLeft: Int
    /// A dry run says "simulation" on the panel: nothing will really be shut down.
    public let simulation: Bool
    /// After the shutdown fired: the follow-up will put the Mac to sleep if it is still on.
    public let pending: Bool
    public let onCancel: @MainActor @Sendable () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressed = false

    public init(
        secondsLeft: Int, simulation: Bool = false, pending: Bool = false,
        onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        self.secondsLeft = secondsLeft
        self.simulation = simulation
        self.pending = pending
        self.onCancel = onCancel
    }

    private var title: String {
        let base = pending ? "MISE EN VEILLE DU MAC" : "EXTINCTION DU MAC"
        return simulation ? "\(base) · \(Wording.dryRunBadge)" : base
    }

    /// "Extinction dans 1 seconde", "Veille dans 43 secondes".
    public static func spokenCountdown(secondsLeft: Int, pending: Bool) -> String {
        "\(pending ? "Veille" : "Extinction") dans \(secondsLeft) \(Wording.plural(secondsLeft, "seconde"))"
    }

    private var subtitle: String {
        if pending { return "Si le Mac est encore allumé (une app a refusé)." }
        return simulation ? "Tous les agents ont fini. Simulation : rien ne sera éteint." : "Tous les agents ont fini."
    }

    public var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(Palette.tertiary)
                .padding(.bottom, 14)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(secondsLeft))
                    .font(.system(size: 104, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.amber)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: secondsLeft)
                Text("s")
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spokenCountdown(secondsLeft: secondsLeft, pending: pending))

            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(Palette.secondary)
                .padding(.top, 2)
                .padding(.bottom, 22)

            Button(action: { onCancel() }) {
                Text(Wording.cancel)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Palette.onAmber)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Palette.amber))
            }
            .buttonStyle(PressableStyle(reduceMotion: reduceMotion))
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(pending ? "Annuler la mise en veille" : "Annuler l’extinction")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .frame(width: 320)
        .background(Backdrop())
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .preferredColorScheme(.dark)
    }
}

/// Sinks slightly and dims while pressed.
struct PressableStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
