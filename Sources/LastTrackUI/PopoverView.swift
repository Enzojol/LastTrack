import LastTrackCore
import SwiftUI

/// Callbacks from the views to the app. The views never act on their own.
public struct PopoverActions: Sendable {
    /// Shutdown switch moved: true arms, false disarms (also cancels a countdown).
    public var setShutdownArmed: @MainActor @Sendable (Bool) -> Void
    /// Lid-awake switch moved.
    public var setLidAwake: @MainActor @Sendable (Bool) -> Void
    /// Click on "permission needed" or "reinstall permission": run the install prompt.
    public var requestPermission: @MainActor @Sendable () -> Void
    /// Click on "Restore sleep" (SleepDisabled stuck at 1): run the prompt that resets it.
    public var resetSleep: @MainActor @Sendable () -> Void
    /// "Cancel" in the countdown panel.
    public var cancelCountdown: @MainActor @Sendable () -> Void
    /// "Open at Login" toggled.
    public var setLaunchAtLogin: @MainActor @Sendable (Bool) -> Void
    /// "Prevent Sleep While Agents Work" toggled.
    public var setKeepAwakeWhileWorking: @MainActor @Sendable (Bool) -> Void
    /// "Quit".
    public var quit: @MainActor @Sendable () -> Void
    /// The selector beside the end-action switch moved.
    public var setEndAction: @MainActor @Sendable (EndAction) -> Void
    /// A "Keep Awake" menu choice with a duration or "until turned off".
    public var startManualHold: @MainActor @Sendable (ManualHoldSpan) -> Void
    /// "Stop Keeping Awake".
    public var stopManualHold: @MainActor @Sendable () -> Void
    /// "Until a Time…": open the clock-time chooser.
    public var chooseManualHoldTime: @MainActor @Sendable () -> Void
    /// "Settings…", and "Turn On" in the notification hint (the permission is asked only there).
    public var openSettings: @MainActor @Sendable () -> Void
    /// "Not Now" in the notification hint.
    public var dismissNotificationHint: @MainActor @Sendable () -> Void
    /// A click on a session row: bring the application that runs the process `pid` to the front.
    public var showSessionApp: @MainActor @Sendable (Int32) -> Void

    public init(
        setShutdownArmed: @escaping @MainActor @Sendable (Bool) -> Void,
        setLidAwake: @escaping @MainActor @Sendable (Bool) -> Void,
        requestPermission: @escaping @MainActor @Sendable () -> Void,
        cancelCountdown: @escaping @MainActor @Sendable () -> Void,
        setLaunchAtLogin: @escaping @MainActor @Sendable (Bool) -> Void,
        setKeepAwakeWhileWorking: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
        resetSleep: @escaping @MainActor @Sendable () -> Void = {},
        quit: @escaping @MainActor @Sendable () -> Void,
        setEndAction: @escaping @MainActor @Sendable (EndAction) -> Void = { _ in },
        startManualHold: @escaping @MainActor @Sendable (ManualHoldSpan) -> Void = { _ in },
        stopManualHold: @escaping @MainActor @Sendable () -> Void = {},
        chooseManualHoldTime: @escaping @MainActor @Sendable () -> Void = {},
        openSettings: @escaping @MainActor @Sendable () -> Void = {},
        dismissNotificationHint: @escaping @MainActor @Sendable () -> Void = {},
        showSessionApp: @escaping @MainActor @Sendable (Int32) -> Void = { _ in }
    ) {
        self.setEndAction = setEndAction
        self.startManualHold = startManualHold
        self.stopManualHold = stopManualHold
        self.chooseManualHoldTime = chooseManualHoldTime
        self.openSettings = openSettings
        self.dismissNotificationHint = dismissNotificationHint
        self.showSessionApp = showSessionApp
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


/// The `MenuBarExtra` window content, `Metrics.panelWidth` wide.
///
/// Draws `state` only, every word from `L10n.current` (the process language, read when the view is
/// drawn). Top to bottom: the headline with the activity bars and the badges of what is on; the
/// sessions at work with their notes, subagents and "+ N more", then the sessions waiting for you
/// (scrolling past `Metrics.listMaxHeight`), or a calm empty state; the two switches with their
/// lines, warnings and actions; the notification offer; the footer with the idle-sleep and power
/// lines and the menu.
///
/// It draws no background: on macOS 26 the system already puts the window on Liquid Glass, and a
/// second glass surface inside it would read as a darker slab. Structure comes from spacing,
/// dividers and the type.
///
/// Time comes from the motion clock: the times tick once a second and the activity bars step,
/// each in its own timeline, only while the window is on screen and the schedule allows it
/// (`MotionSchedule`); a fixed instant when rendered off screen.
public struct PopoverView: View {
    public let state: PopoverState
    public let actions: PopoverActions

    @Environment(\.staticRender) private var staticRender
    @State private var onScreen = false

    public init(state: PopoverState, actions: PopoverActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        let model = PanelModel(state)
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(state: state, model: model, visible: onScreen)
                .padding(.bottom, Metrics.sectionSpacing)
            AgentSection(state: state, model: model, visible: onScreen, onShowApp: actions.showSessionApp)
            Divider()
                .padding(.vertical, Metrics.sectionSpacing)
            SwitchesSection(state: state, model: model, actions: actions)
            if model.notificationHint {
                NotificationHintLine(actions: actions)
                    .padding(.top, Metrics.sectionSpacing)
            }
            Divider()
                .padding(.vertical, Metrics.sectionSpacing)
            FooterBar(state: state, model: model, actions: actions)
        }
        .padding(Metrics.panelPadding)
        .frame(width: Metrics.panelWidth)
        .background {
            if !staticRender { WindowVisibilityProbe(onScreen: $onScreen) }
        }
    }
}
