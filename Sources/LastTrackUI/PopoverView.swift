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


/// The `MenuBarExtra` window content, 320 pt wide: a mid-2000s mini hi-fi front panel.
///
/// Draws `state` only, every word from `L10n.current` (the process language, read when the view is
/// drawn). Top to bottom: the display (headline with level bars, lit legends, the tracks of the
/// working sessions with their subagents, notes and "+ N more", the paused tracks of the sessions
/// waiting for you, max about 360 pt then scroll); the control strip (the two slide switches with
/// their lamps and state lines, the permission and stuck-awake actions, the Automation warning,
/// the control-socket problem); the foot of the plate (the idle-sleep line, the power reading
/// and the menu). The plate is aluminium in Light and graphite in Dark; the display and the strip
/// are the same in both.
///
/// Time comes from the motion clock: a live timeline only while the window is on screen and
/// something works (`MotionSchedule`), a fixed instant when rendered off screen.
public struct PopoverView: View {
    public let state: PopoverState
    public let actions: PopoverActions

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @State private var onScreen = false

    /// The level bars step at 7 fps and a segment's afterglow fades in 0.5 s, so 14 frames a
    /// second shows both.
    private static let frameInterval: TimeInterval = 1.0 / 14

    public init(state: PopoverState, actions: PopoverActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        let model = PanelModel(state)
        // The schedule decides whether a timeline runs at all; while it does, the level bars and
        // the segments' afterglow need `frameInterval`, and Reduce Motion keeps the plain tick.
        let interval = MotionSchedule.popoverInterval(state, visible: onScreen, reduceMotion: reduceMotion)
            .map { reduceMotion ? $0 : Self.frameInterval }
        VStack(alignment: .leading, spacing: 0) {
            ClockReader(interval: interval) { now in
                DisplayPanel(state: state, model: model, now: now, onShowApp: actions.showSessionApp)
            }
            SwitchesSection(state: state, model: model, actions: actions)
                .padding(.top, 8)
            if model.notificationHint {
                NotificationHintLine(actions: actions)
            }
            FooterBar(state: state, model: model, actions: actions)
        }
        .padding(8)
        .frame(width: 320)
        .background(Plate(finish: Finish(colorScheme), increasedContrast: contrast == .increased).equatable())
        .background {
            if !staticRender { WindowVisibilityProbe(onScreen: $onScreen) }
        }
    }
}
