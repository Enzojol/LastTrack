import AppKit
import LastTrackCore
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public enum PreviewRenderError: Error, Equatable, CustomStringConvertible {
    case renderFailed
    case writeFailed(String)

    public var description: String {
        switch self {
        case .renderFailed: "the view produced no image"
        case .writeFailed(let path): "could not write PNG to \(path)"
        }
    }
}

/// Off-screen rendering for `LastTrackApp --render-preview <png path>`, `--render-review <folder>`
/// and the tests, which have no screen to look at. Each view is laid out in a window that is never
/// shown and drawn into a bitmap by AppKit, so system controls (switches, segmented pickers, menus,
/// steppers, date pickers) draw as they do on screen; glass cannot be drawn this way, and
/// `Glass.swift` puts an opaque stand-in in its place. The views get a frozen motion clock, so a
/// render is one exact frame, and are told to skip what only a live window has (the window probe,
/// scrolling). The menu-bar panel and the countdown alert are drawn on a `Stage`.
public enum PreviewRenderer {
    /// Pixel scale of every preview.
    static let scale: CGFloat = 2

    @MainActor
    /// The menu-bar panel on its stage: `Stage.margin` of backdrop around a stand-in window
    /// `Metrics.panelWidth` wide.
    public static func renderPNG(_ state: PopoverState, to url: URL, colorScheme: ColorScheme = .dark, now: Date = Date()) throws {
        try write(Stage.panel(popover(state, now: now)), colorScheme: colorScheme, to: url)
    }

    /// The countdown alert on the dark backdrop: it always shows in the dark appearance.
    @MainActor
    public static func renderCountdownPNG(secondsLeft: Int, pending: Bool = false, simulation: Bool = false, to url: URL) throws {
        try write(
            Stage.alert(CountdownPanelView(secondsLeft: secondsLeft, simulation: simulation, pending: pending, onCancel: {})),
            colorScheme: .dark, to: url)
    }

    /// The countdown alert of a given kind (the end action `sleep` among them).
    @MainActor
    public static func renderCountdownPNG(secondsLeft: Int, kind: CountdownKind, simulation: Bool = false, to url: URL) throws {
        try write(
            Stage.alert(CountdownPanelView(secondsLeft: secondsLeft, simulation: simulation, kind: kind, onCancel: {})),
            colorScheme: .dark, to: url)
    }

    /// The Settings window's content, on the window background.
    @MainActor
    public static func renderSettingsPNG(_ state: SettingsState, to url: URL, colorScheme: ColorScheme = .dark) throws {
        try write(Stage.window(SettingsView(state: state, actions: .noop)), colorScheme: colorScheme, to: url)
    }

    /// The clock-time chooser of the manual hold, set from `initial`, on the window background.
    @MainActor
    public static func renderClockChooserPNG(initial: Date, to url: URL, colorScheme: ColorScheme = .dark) throws {
        try write(
            Stage.window(ClockChooserView(initial: initial, onStart: { _ in }, onCancel: {})),
            colorScheme: colorScheme, to: url)
    }

    // MARK: Review set

    /// The states the review set draws: each in English and French, light and dark.
    public enum ReviewCase: String, CaseIterable, Sendable {
        case busy
        case empty
        case waiting
        case armedLid = "armed-lid"
        case warning
        case helper
        case stuck
        case countdown
        case countdownBlocked = "countdown-blocked"
        case sleepSelected = "sleep-selected"
        case sleepCountdown = "sleep-countdown"
        case manualHold = "manual-hold"
        case mixedTools = "mixed-tools"
        case profiles
        case profilesWithTools = "profiles-tools"
        case capReleased = "cap-released"
        case uncertain
        case notificationHint = "notification-hint"
        /// The permission could not be installed: the line under the lid-closed switch says why.
        case permissionProblem = "permission-problem"
        /// A rule from an earlier version is still in place: its line and the reinstall button.
        case olderRule = "older-rule"
        /// Open at Login was refused for this copy.
        case loginRefused = "login-refused"
        /// Armed to shut down without the Automation permission: everything says sleep.
        case sleepInstead = "sleep-instead"
        /// The same, counting down.
        case sleepInsteadCountdown = "sleep-instead-countdown"
    }

    /// The popover state of a review case, relative to `now`.
    public static func state(for reviewCase: ReviewCase, now: Date) -> PopoverState {
        var state = reviewState(for: reviewCase, now: now)
        // The notification offer shows on a fresh install; only its own case draws it, so the other
        // cases keep the look they had.
        state.showsNotificationHint = reviewCase == .notificationHint
        return state
    }

    private static func reviewState(for reviewCase: ReviewCase, now: Date) -> PopoverState {
        var state = PopoverState.sampleBusyNight(now: now)
        switch reviewCase {
        case .busy:
            break
        case .empty:
            state = .sampleEmpty(now: now)
        case .waiting:
            // Nobody at work, two sessions waiting for an answer, still counted as work for 7 min.
            state = .sampleEmpty(now: now)
            state.waiting = [
                .init(id: "w1", name: "Gym tracker", since: now - 3 * 60 - 12),
                .init(id: "w2", name: "Portfolio redesign", since: now - 48),
            ]
            state.waitingHoldSeconds = 7 * 60
            state.idleSleepPrevented = true
        case .armedLid:
            state.sessions = Array(state.sessions.prefix(1))
            state.sessions[0].children = Array(state.sessions[0].children.prefix(3))
            state.sessions[0].hiddenChildCount = 0
            state.agentCount = 4
            state.waiting = []
            state.lidAwakeScope = .always
            state.shutdown = .armed(grace: 120)
            state.lidAwake = .holding
            state.bar = BarItemState(symbol: .shutdownArmed, count: 4)
        case .warning:
            state.sessions = Array(state.sessions.suffix(1))
            state.sessions[0].suspended = true
            state.sessions[0].idleShellCount = 1
            state.sessions[0].backgroundShellCount = 2
            state.agentCount = 2
            state.lidAwake = .releasedBattery(percent: 12)
            state.automationConsentIssue = .denied
            state.controlSocketUnavailable = true
            state.power = PowerReadings(
                onBattery: false, batteryPercent: nil, thermal: .critical, lidClosed: false, sleepDisabled: false,
                batteryUnreadable: true)
        case .helper:
            state = .sampleEmpty(now: now)
            state.lidAwake = .needsPermission
            state.dryRun = true
        case .stuck:
            state = .sampleEmpty(now: now)
            state.sleepDisabledStuck = true
        case .countdown:
            state = .sampleEmpty(now: now)
            state.shutdown = .countdown(secondsLeft: 43)
            state.bar = BarItemState(symbol: .shutdownArmed, count: nil)
        case .countdownBlocked:
            state = .sampleEmpty(now: now)
            state.pendingSleepSecondsLeft = 74
        case .sleepSelected:
            state.endAction = .sleep
            state.waiting = []
        case .sleepCountdown:
            state = .sampleEmpty(now: now)
            state.endAction = .sleep
            state.shutdown = .countdown(secondsLeft: 43)
            state.endActionLocked = true
            state.bar = BarItemState(symbol: .shutdownArmed, count: nil)
        case .manualHold:
            // Nobody at work, kept awake by hand for two hours, 1 h 59 left; the idle hold follows it.
            state = .sampleEmpty(now: now)
            state.manualHold = ManualHoldDisplay(endsAt: now + 7140, secondsLeft: 7140)
            state.idleSleepPrevented = true
        case .mixedTools:
            state.sessions = [
                .init(
                    id: "c1", name: "Menu-bar app for the Mac", since: now - (64 * 60 + 12),
                    children: [
                        .init(id: "a1", name: "build:scan", kind: .workflow, since: now - 61 * 60),
                        .init(id: "a2", name: "verify:policy", kind: .workflow, since: now - 9 * 60),
                    ],
                    pid: 11773, cwd: "/Users/me/Code/menubar-app"),
                .init(
                    id: "codex-0193", name: "billing-service", since: now - 18 * 60, pid: 5120,
                    cwd: "/Users/me/Code/billing-service", kind: .codex, source: .rollout),
                .init(
                    id: ProcessOnlyAgents.sessionID(pid: 7731), name: "gemini", since: now - 7 * 60, pid: 7731,
                    cwd: "/Users/me/Code/docs-site", kind: .other, source: .process),
            ]
            state.waiting = [.init(id: "w-codex", name: "api-client", since: now - 95, pid: 5188, kind: .codex)]
            state.agentCount = 5
            state.showsToolBadges = true
            state.lidAwake = .ready
        case .profiles:
            state.sessions = [
                .init(id: "p1", name: "Portfolio redesign", since: now - 12 * 60, backgroundShellCount: 1, pid: 3220, profile: ".claude"),
                .init(
                    id: "p2", name: "Client audit", since: now - 41 * 60,
                    children: [.init(id: "p2a", name: "link audit", kind: .agent, since: now - 4 * 60)], pid: 6120,
                    profile: ".claude-work"),
            ]
            state.waiting = [.init(id: "pw", name: "Release notes", since: now - 3 * 60, pid: 6400, profile: ".claude-work")]
            state.agentCount = 3
            state.showsProfiles = true
        case .profilesWithTools:
            // Two Claude folders and a Codex session: the tool and the folder share one mark.
            state = reviewState(for: .profiles, now: now)
            state.sessions[1].profile = ".claude-client-acme-corporation"
            state.sessions.append(.init(
                id: "codex-0193", name: "billing-service", since: now - 18 * 60, pid: 5120,
                cwd: "/Users/me/Code/billing-service", kind: .codex, source: .rollout))
            state.agentCount = 4
            state.showsToolBadges = true
        case .capReleased:
            // The lid-closed hold ran for its 12 hours: released, the switch still on.
            state.sessions = Array(state.sessions.prefix(1))
            state.sessions[0].children = Array(state.sessions[0].children.prefix(2))
            state.sessions[0].hiddenChildCount = 0
            state.agentCount = 3
            state.waiting = []
            state.lidAwake = .releasedTimeLimit
            state.power = PowerReadings(onBattery: false, batteryPercent: 100, thermal: .nominal, lidClosed: true, sleepDisabled: false)
            state.bar = BarItemState(symbol: .shutdownArmed, count: 3)
        case .uncertain:
            // A session stuck on "busy" with no sign of life: it keeps nothing awake and holds the
            // end action off.
            state.sessions = Array(state.sessions.suffix(1))
            state.agentCount = 2
            state.waiting = []
            state.uncertainCount = 1
        case .notificationHint:
            state = .sampleEmpty(now: now)
            state.displayHeld = false
        case .permissionProblem:
            state = .sampleEmpty(now: now)
            state.lidAwake = .needsPermission
            state.privilegeInstallProblem = .invalidUserName("john smith")
        case .olderRule:
            state = .sampleEmpty(now: now)
            state.lidAwake = .ready
            state.olderRuleGrantsShutdown = true
        case .loginRefused:
            state = .sampleEmpty(now: now)
            state.loginItemRefused = true
        case .sleepInstead:
            // The end action is shut down, the permission is refused: the Mac will sleep.
            state = reviewState(for: .armedLid, now: now)
            state.endAction = .shutdown
            state.shutdownFallsBackToSleep = true
            state.automationConsentIssue = .denied
        case .sleepInsteadCountdown:
            state = .sampleEmpty(now: now)
            state.endAction = .shutdown
            state.shutdownFallsBackToSleep = true
            state.automationConsentIssue = .unknown
            state.shutdown = .countdown(secondsLeft: 43)
            state.endActionLocked = true
            state.bar = BarItemState(symbol: .shutdownArmed, count: nil)
        }
        return state
    }

    /// The new windows for the same review: the Settings window (defaults, and a filled-in one with
    /// notifications refused by macOS), the clock-time chooser and the countdown panel of the end
    /// action `sleep`, in both languages and both appearances (the panel is always dark).
    @MainActor
    @discardableResult
    public static func renderWindowsSet(to folder: URL, now: Date = Date()) throws -> [URL] {
        try run(windowsJobs(folder: folder, now: now), in: folder)
    }

    /// The same, letting other work on the main actor run between two images.
    @MainActor
    @discardableResult
    public static func renderWindowsSet(to folder: URL, now: Date = Date()) async throws -> [URL] {
        try await run(windowsJobs(folder: folder, now: now), in: folder)
    }

    /// Writes the review set to `folder`: every case in both languages and both appearances, the
    /// countdown panel in both languages, eight frames of the busy popover side by side over two
    /// seconds in each appearance, a sheet of the menu-bar glyphs, and a probe of the system
    /// controls in each appearance (it shows at a glance whether this Mac draws them off screen).
    /// Returns the files written.
    @MainActor
    @discardableResult
    public static func renderReviewSet(to folder: URL, now: Date = Date()) throws -> [URL] {
        try run(reviewJobs(folder: folder, now: now), in: folder)
    }

    /// The same, letting other work on the main actor run between two images.
    @MainActor
    @discardableResult
    public static func renderReviewSet(to folder: URL, now: Date = Date()) async throws -> [URL] {
        try await run(reviewJobs(folder: folder, now: now), in: folder)
    }

    /// One image of a set: where it goes, the language it speaks, and how it is drawn.
    private struct Job {
        let url: URL
        let language: Language
        let draw: @MainActor (URL) throws -> Void
    }

    @MainActor
    private static func run(_ jobs: [Job], in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for job in jobs {
            try Language.withLanguage(job.language) { try job.draw(job.url) }
        }
        return jobs.map(\.url)
    }

    @MainActor
    private static func run(_ jobs: [Job], in folder: URL) async throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for job in jobs {
            try Language.withLanguage(job.language) { try job.draw(job.url) }
            await Task.yield()
        }
        return jobs.map(\.url)
    }

    private static let appearances: [(ColorScheme, String)] = [(.light, "light"), (.dark, "dark")]

    private static func windowsJobs(folder: URL, now: Date) -> [Job] {
        var filled = Settings(
            endAction: .sleep, lidHoldCapHours: 0, keepDisplayOn: true, notificationsEnabled: true, notifyWaiting: false,
            notificationsHideNames: true, customAgentNames: ["crush", "my-agent"], extraClaudeRoots: ["~/.claude-work"])
        filled.grace = 300
        let states: [(String, SettingsState)] = [
            ("settings", SettingsState(settings: .defaults, notificationAuthorization: .notDetermined)),
            ("settings-filled", SettingsState(settings: filled, notificationAuthorization: .denied, endActionLocked: true)),
        ]
        var jobs: [Job] = []
        for language in Language.allCases {
            func job(_ name: String, _ draw: @escaping @MainActor (URL) throws -> Void) {
                jobs.append(Job(url: folder.appending(path: name), language: language, draw: draw))
            }
            for (scheme, name) in appearances {
                for (stem, state) in states {
                    job("\(stem)-\(language.rawValue)-\(name).png") { try renderSettingsPNG(state, to: $0, colorScheme: scheme) }
                }
                job("clock-chooser-\(language.rawValue)-\(name).png") { try renderClockChooserPNG(initial: now, to: $0, colorScheme: scheme) }
            }
            job("sleep-countdown-panel-\(language.rawValue).png") { try renderCountdownPNG(secondsLeft: 43, kind: .endAction(.sleep), to: $0) }
        }
        return jobs
    }

    private static func reviewJobs(folder: URL, now: Date) -> [Job] {
        // The states start on a whole second and are drawn 0.6 s later, so no digit is caught at
        // the instant it changes; the eight frames then cross a second boundary twice.
        let stateTime = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
        let base = stateTime + 0.6
        var jobs: [Job] = []
        func job(_ name: String, _ language: Language = .english, _ draw: @escaping @MainActor (URL) throws -> Void) {
            jobs.append(Job(url: folder.appending(path: name), language: language, draw: draw))
        }
        for language in Language.allCases {
            for reviewCase in ReviewCase.allCases {
                for (scheme, name) in appearances {
                    job("\(reviewCase.rawValue)-\(language.rawValue)-\(name).png", language) {
                        try renderPNG(state(for: reviewCase, now: stateTime), to: $0, colorScheme: scheme, now: base)
                    }
                }
            }
            job("countdown-panel-\(language.rawValue).png", language) { try renderCountdownPNG(secondsLeft: 43, to: $0) }
            // The alert of the shutdown that will be a sleep, worded from the state that says so.
            job("sleep-instead-countdown-panel-\(language.rawValue).png", language) {
                try renderCountdownPNG(
                    secondsLeft: 43, kind: state(for: .sleepInsteadCountdown, now: stateTime).countdownKind, to: $0)
            }
            job("countdown-blocked-panel-\(language.rawValue).png", language) {
                try renderCountdownPNG(secondsLeft: 74, pending: true, to: $0)
            }
            job("countdown-dry-run-panel-\(language.rawValue).png", language) {
                try renderCountdownPNG(secondsLeft: 9, simulation: true, to: $0)
            }
        }
        for (scheme, name) in appearances {
            job("busy-frames-en-\(name).png") {
                try renderFrames(state: motionState(now: stateTime), from: base, frames: 8, step: 0.25, colorScheme: scheme, to: $0)
            }
        }
        job("menu-bar-glyphs.png") { try write(GlyphSheet(now: base), colorScheme: .dark, to: $0) }
        for (scheme, name) in appearances {
            job("controls-probe-\(name).png") { try write(Stage.window(ControlsProbe()), colorScheme: scheme, to: $0) }
        }
        return jobs
    }

    // MARK: Captures

    /// The Settings form is taller than a screen, so its captures show it in three parts: together
    /// they hold every section, once.
    public static let settingsCaptureSections: [[ConfigSection]] = [[.endAction, .power], [.notifications], [.agents, .general]]

    /// The states `LastTrackApp --capture-review` puts on screen, each in both languages and both
    /// appearances. The file of a case is `<rawValue>-<language>-<light|dark>.png`.
    public enum CaptureCase: String, CaseIterable, Sendable {
        case busy
        case empty
        case waiting
        case armedLid = "armed-lid"
        case warning
        case manualHold = "manual-hold"
        case countdown = "countdown-panel"
        case sleepCountdown = "sleep-countdown-panel"
        case settings
        case settingsNotifications = "settings-notifications"
        case settingsMore = "settings-more"
        case clockChooser = "clock-chooser"
        case permissionProblem = "permission-problem"
        case olderRule = "older-rule"
        case loginRefused = "login-refused"
        case sleepInstead = "sleep-instead"
        case sleepInsteadCountdown = "sleep-instead-countdown-panel"

        /// The window a case is shown in, as the app shows it.
        public enum Window: Sendable, Equatable {
            /// The menu-bar panel: a clear borderless window, the content on one glass surface, as
            /// `MenuBarExtra` gives it on macOS 26.
            case menuBarPanel
            /// The countdown alert: a clear borderless window in the dark appearance; the view
            /// draws its own glass.
            case alert
            /// A standard titled window (Settings, the clock chooser).
            case titled
        }

        public var window: Window {
            switch self {
            case .busy, .empty, .waiting, .armedLid, .warning, .manualHold, .permissionProblem, .olderRule, .loginRefused,
                 .sleepInstead: .menuBarPanel
            case .countdown, .sleepCountdown, .sleepInsteadCountdown: .alert
            case .settings, .settingsNotifications, .settingsMore, .clockChooser: .titled
            }
        }

        /// The title of a titled window, in the current language.
        public var title: String? {
            switch self {
            case .settings, .settingsNotifications, .settingsMore: L10n.current.settingsWindowTitle
            case .clockChooser: L10n.current.manualHoldClockPrompt
            default: nil
            }
        }

        /// The live view of the case: real controls and real glass, its times frozen at `instant`
        /// for a state that starts at `stateTime`.
        @MainActor
        public func view(stateTime: Date, instant: Date) -> AnyView {
            switch self {
            case .busy: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .busy, now: stateTime), now: instant)
            case .empty: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .empty, now: stateTime), now: instant)
            case .waiting: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .waiting, now: stateTime), now: instant)
            case .armedLid: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .armedLid, now: stateTime), now: instant)
            case .warning: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .warning, now: stateTime), now: instant)
            case .manualHold: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .manualHold, now: stateTime), now: instant)
            case .permissionProblem:
                PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .permissionProblem, now: stateTime), now: instant)
            case .olderRule: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .olderRule, now: stateTime), now: instant)
            case .loginRefused: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .loginRefused, now: stateTime), now: instant)
            case .sleepInstead: PreviewRenderer.capturedPanel(PreviewRenderer.state(for: .sleepInstead, now: stateTime), now: instant)
            case .sleepInsteadCountdown:
                AnyView(
                    CountdownPanelView(
                        secondsLeft: 43, kind: PreviewRenderer.state(for: .sleepInsteadCountdown, now: stateTime).countdownKind,
                        onCancel: {})
                        .environment(\.motionClock, .frozen(at: instant)))
            case .countdown:
                AnyView(
                    CountdownPanelView(secondsLeft: 43, kind: .endAction(.shutdown), onCancel: {})
                        .environment(\.motionClock, .frozen(at: instant)))
            case .sleepCountdown:
                AnyView(
                    CountdownPanelView(secondsLeft: 43, kind: .endAction(.sleep), onCancel: {})
                        .environment(\.motionClock, .frozen(at: instant)))
            case .settings:
                AnyView(
                    SettingsView(
                        state: SettingsState(settings: .defaults, notificationAuthorization: .notDetermined), actions: .noop,
                        sections: PreviewRenderer.settingsCaptureSections[0]))
            case .settingsNotifications:
                AnyView(
                    SettingsView(
                        state: SettingsState(settings: .defaults, notificationAuthorization: .notDetermined), actions: .noop,
                        sections: PreviewRenderer.settingsCaptureSections[1]))
            case .settingsMore:
                AnyView(
                    SettingsView(
                        state: SettingsState(settings: .defaults, notificationAuthorization: .notDetermined), actions: .noop,
                        sections: PreviewRenderer.settingsCaptureSections[2]))
            case .clockChooser:
                AnyView(
                    ClockChooserView(initial: stateTime, onStart: { _ in }, onCancel: {})
                        .environment(\.motionClock, .frozen(at: instant)))
            }
        }
    }

    /// The busy panel of the motion frames at `instant`, for the captured animation.
    @MainActor
    public static func capturedMotionFrame(stateTime: Date, instant: Date) -> AnyView {
        capturedPanel(motionState(now: stateTime), now: instant)
    }

    /// Backdrop shown around a captured surface, in points: the stage's margin.
    public static var captureMargin: CGFloat { Stage.margin }

    /// The panel as `MenuBarExtra` hosts it: `Metrics.panelWidth` wide on one glass surface.
    @MainActor
    private static func capturedPanel(_ state: PopoverState, now: Date) -> AnyView {
        AnyView(
            popover(state, now: now)
                .frame(width: Metrics.panelWidth)
                .glassSurface(in: RoundedRectangle(cornerRadius: Stage.panelRadius, style: .continuous)))
    }

    /// The busy night with one agent started 52 s ago, so the frames show a time ticking over.
    static func motionState(now: Date) -> PopoverState {
        var state = state(for: .busy, now: now)
        state.sessions[1].children.insert(.init(id: "motion-new", name: "link check", kind: .agent, since: now - 52), at: 0)
        return state
    }

    /// `frames` renders of the popover `step` seconds apart, side by side on one backdrop, each on
    /// its stand-in window and labelled with its time on the injected clock.
    @MainActor
    static func renderFrames(
        state: PopoverState, from start: Date, frames: Int, step: TimeInterval, colorScheme: ColorScheme, to url: URL
    ) throws {
        let row = HStack(alignment: .top, spacing: Stage.margin) {
            ForEach(0..<frames, id: \.self) { index in
                let now = start + Double(index) * step
                VStack(spacing: 8) {
                    Text(verbatim: String(format: "t + %.2f s", Double(index) * step))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Stage.panelWindow(popover(state, now: now))
                }
            }
        }
        .padding(Stage.margin)
        .background { StageBackdrop() }
        try write(row, colorScheme: colorScheme, to: url)
    }

    @MainActor
    static func popover(_ state: PopoverState, now: Date) -> some View {
        PopoverView(state: state, actions: .noop)
            .environment(\.motionClock, .frozen(at: now))
    }

    /// Draws `content` at `scale` in `colorScheme` and writes it as a PNG.
    @MainActor
    private static func write(_ content: some View, colorScheme: ColorScheme, to url: URL) throws {
        let image = try OffscreenHost.image(of: content.environment(\.staticRender, true), colorScheme: colorScheme, scale: scale)
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PreviewRenderError.writeFailed(url.path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PreviewRenderError.writeFailed(url.path) }
    }
}

/// Lays a view out in a window that is never put on screen and has AppKit draw it into a bitmap.
///
/// SwiftUI's `ImageRenderer` cannot draw the controls AppKit backs (a switch, a segmented picker, a
/// menu button come out as yellow boxes); drawing the hosting view itself can. Nothing is shown,
/// nothing is captured from the screen, and no permission is needed.
@MainActor
private enum OffscreenHost {
    /// Far from any display, so even a window server that maps it would show nothing.
    private static let origin = NSPoint(x: -30_000, y: -30_000)

    static func image(of content: some View, colorScheme: ColorScheme, scale: CGFloat) throws -> CGImage {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: content.environment(\.colorScheme, colorScheme))
        let window = KeyLookWindow(
            contentRect: NSRect(origin: origin, size: NSSize(width: 100, height: 100)),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        // Whole pixels, so the bitmap has no half-covered edge.
        let fitting = host.fittingSize
        let pixelWidth = Int((fitting.width * scale).rounded(.up))
        let pixelHeight = Int((fitting.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0 else { throw PreviewRenderError.renderFailed }
        let size = NSSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw PreviewRenderError.renderFailed }
        context.scaleBy(x: scale, y: scale)
        host.displayIgnoringOpacity(host.bounds, in: NSGraphicsContext(cgContext: context, flipped: false))
        guard let image = context.makeImage() else { throw PreviewRenderError.renderFailed }
        return image
    }
}

/// A window whose controls draw as in the frontmost window although it is never shown or key:
/// accent-coloured switches, a selected segment in the accent colour, a tinted prominent button,
/// which is what a person sees in the open panel. AppKit asks the window `hasKeyAppearance`, an
/// undocumented question; should a later macOS stop asking, the controls draw in their inactive
/// grey and the render is otherwise the same.
private final class KeyLookWindow: NSWindow {
    @objc func hasKeyAppearance() -> Bool { true }
}

/// The system controls the redesigned views use, with text in the three label levels and a
/// symbol: if any of them comes out wrong here, the renders of the real views cannot be trusted.
private struct ControlsProbe: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "Primary label").foregroundStyle(.primary)
            Text(verbatim: "Secondary label").foregroundStyle(.secondary)
            Text(verbatim: "Tertiary label").foregroundStyle(.tertiary)
            Label {
                Text(verbatim: "Caution with a symbol")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(Tone.caution)
            Toggle(isOn: .constant(true)) { Text(verbatim: "Switch, on") }.toggleStyle(.switch)
            Toggle(isOn: .constant(false)) { Text(verbatim: "Switch, off") }.toggleStyle(.switch)
            Picker(selection: .constant(0)) {
                Text(verbatim: "Shut Down").tag(0)
                Text(verbatim: "Sleep").tag(1)
            } label: {
                Text(verbatim: "End action")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Menu {
                    Button {} label: { Text(verbatim: "Item") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button {} label: { Text(verbatim: "Bordered") }.buttonStyle(.bordered)
                Button {} label: { Text(verbatim: "Prominent").foregroundStyle(Tone.onFill) }.glassButton(prominent: true, tint: Tone.cautionFill)
            }
            Stepper(value: .constant(3)) { Text(verbatim: "Stepper 3").monospacedDigit() }
            Text(verbatim: "43").font(.countdownNumeral)
        }
        .padding(16)
        .frame(width: Metrics.panelWidth, alignment: .leading)
    }
}

/// Every menu-bar glyph on a light and a dark bar, at 18 pt and enlarged four times.
private struct GlyphSheet: View {
    let now: Date

    private var rows: [(String, MenuBarGlyph, Int?)] {
        [
            ("idle", .idle, nil),
            ("working, frame 0", .working(levels: MenuBarGlyph.levels(frame: 0)), 12),
            ("working, frame 1", .working(levels: MenuBarGlyph.levels(frame: 1)), 12),
            ("waiting", .waiting, nil),
            ("lid held", .lidHeld(.bars(MenuBarGlyph.stillLevels)), 12),
            ("lid held, nobody", .lidHeld(.flat), nil),
            ("armed", .armed(.bars(MenuBarGlyph.stillLevels)), 12),
            ("armed, nobody", .armed(.flat), nil),
            ("countdown", .countdown, nil),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 16) {
                    Text(row.0)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 110, alignment: .leading)
                    bar(row.1, count: row.2, light: true)
                    bar(row.1, count: row.2, light: false)
                    Image(nsImage: row.1.image()).resizable().renderingMode(.template).interpolation(.none)
                        .foregroundStyle(.white).frame(width: 72, height: 72)
                        .background(Color(white: 0.09))
                }
            }
        }
        .padding(16)
        .background(Color(white: 0.04))
    }

    private func bar(_ glyph: MenuBarGlyph, count: Int?, light: Bool) -> some View {
        let ink: Color = light ? .black : .white
        return HStack(spacing: 3) {
            Image(nsImage: glyph.image()).renderingMode(.template).foregroundStyle(ink)
            if let count {
                Text(String(count)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(ink)
            }
        }
        .padding(.horizontal, 6)
        .frame(width: 70, height: 24, alignment: .leading)
        .background(light ? Color(white: 0.965) : Color(white: 0.15))
    }
}
