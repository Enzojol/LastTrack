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

    public init(state: PopoverState, actions: PopoverActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        let model = PanelModel(state)
        let interval = MotionSchedule.popoverInterval(state, visible: onScreen, reduceMotion: reduceMotion)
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

/// Reports whether the window holding this view is on screen, so the popover runs no timeline
/// while it is closed or hidden.
struct WindowVisibilityProbe: NSViewRepresentable {
    @Binding var onScreen: Bool

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.report = { visible in
            // Never write state during a view update.
            DispatchQueue.main.async { if onScreen != visible { onScreen = visible } }
        }
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        var report: ((Bool) -> Void)?
        private weak var observed: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            if let observed {
                center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: observed)
                center.removeObserver(self, name: NSWindow.willCloseNotification, object: observed)
            }
            observed = window
            guard let window else {
                report?(false)
                return
            }
            // Selector observers are dropped by the centre when the view goes away.
            center.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            center.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window)
            occlusionChanged()
        }

        @objc private func occlusionChanged() {
            guard let window else {
                report?(false)
                return
            }
            report?(window.isVisible && window.occlusionState.contains(.visible))
        }

        @objc private func windowWillClose() {
            report?(false)
        }
    }
}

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

    private var legends: [PanelModel.LegendItem] {
        let word = kind == .endAction(.sleep) ? L10n.current.endActionSelectorLabel(.sleep) : L10n.current.rowShutdown
        var items = [
            PanelModel.LegendItem(text: word, lit: true, amber: true),
            PanelModel.LegendItem(text: L10n.current.agentsSection, lit: false, amber: true),
        ]
        if simulation { items.append(.init(text: L10n.current.dryRunBadge, lit: true, amber: true)) }
        return items
    }

    private var total: TimeInterval { pending ? Tunables.shutdownFallbackDelay : Tunables.countdownDuration }

    public var body: some View {
        let age = reduceMotion ? .infinity : sinceChange
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(legends, id: \.text) { item in
                        Legend(text: item.text, light: item.lit ? 1 : 0, tube: .amber)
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
