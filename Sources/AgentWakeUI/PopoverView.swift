import AgentWakeCore
import SwiftUI

/// Callbacks from the views to the app. The views never act on their own.
public struct PopoverActions: Sendable {
    /// Shutdown switch moved: true arms, false disarms (also cancels a countdown).
    public var setShutdownArmed: @MainActor @Sendable (Bool) -> Void
    /// Lid-awake switch moved.
    public var setLidAwake: @MainActor @Sendable (Bool) -> Void
    /// Tap on "autorisation requise": run the administrator prompt.
    public var requestPermission: @MainActor @Sendable () -> Void
    /// "Annuler" in the countdown panel.
    public var cancelCountdown: @MainActor @Sendable () -> Void
    /// "Lancer au démarrage" toggled.
    public var setLaunchAtLogin: @MainActor @Sendable (Bool) -> Void
    /// "Quitter".
    public var quit: @MainActor @Sendable () -> Void

    public init(
        setShutdownArmed: @escaping @MainActor @Sendable (Bool) -> Void,
        setLidAwake: @escaping @MainActor @Sendable (Bool) -> Void,
        requestPermission: @escaping @MainActor @Sendable () -> Void,
        cancelCountdown: @escaping @MainActor @Sendable () -> Void,
        setLaunchAtLogin: @escaping @MainActor @Sendable (Bool) -> Void,
        quit: @escaping @MainActor @Sendable () -> Void
    ) {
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
/// `Wording.shutdownSwitchTitle` / `Wording.lidAwakeSwitchTitle` with `state.shutdown.detail` /
/// `state.lidAwake.detail` under them (tapping `.needsPermission` calls `requestPermission`);
/// the footer with `state.power.frenchSummary` and a menu (`Wording.launchAtLogin`, `Wording.quit`).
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
        // Stub.
        VStack(alignment: .leading) {
            Text(state.headline)
            Text(state.shutdown.detail)
            Text(state.lidAwake.detail)
        }
        .padding()
        .frame(width: 320)
    }
}

/// The menu-bar item label.
///
/// Owner of AgentWakeUI must draw a template SF Symbol distinct per `state.symbol` and, when
/// `state.count` is set, the count next to it in monospaced digits.
public struct BarLabel: View {
    public let state: BarItemState

    public init(state: BarItemState) {
        self.state = state
    }

    public var body: some View {
        // Stub.
        Text(state.count.map(String.init) ?? "AW")
    }
}

/// Content of the floating countdown panel (the window itself belongs to AgentWakeApp).
///
/// Owner of AgentWakeUI must show the seconds left very large, a large `Wording.cancel` button
/// calling `onCancel`, in the same look as the popover.
public struct CountdownPanelView: View {
    public let secondsLeft: Int
    public let onCancel: @MainActor @Sendable () -> Void

    public init(secondsLeft: Int, onCancel: @escaping @MainActor @Sendable () -> Void) {
        self.secondsLeft = secondsLeft
        self.onCancel = onCancel
    }

    public var body: some View {
        // Stub.
        VStack {
            Text("\(secondsLeft) s")
            Button(Wording.cancel) { onCancel() }
        }
        .padding()
    }
}
