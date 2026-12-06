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

/// Off-screen rendering for `LastTrackApp --render-preview <png path>` and
/// `--render-review <folder>`, because build agents cannot take screenshots. The views get a frozen
/// motion clock, so a render is one exact frame, and are told to skip what only a live window has
/// (the menu control, the window probe, scrolling).
public enum PreviewRenderer {
    /// Pixel scale of every preview.
    static let scale: CGFloat = 2

    @MainActor
    public static func renderPNG(_ state: PopoverState, to url: URL, colorScheme: ColorScheme = .dark, now: Date = Date()) throws {
        try write(popover(state, colorScheme: colorScheme, now: now), to: url)
    }

    /// The countdown panel, for the same kind of check.
    @MainActor
    public static func renderCountdownPNG(secondsLeft: Int, pending: Bool = false, simulation: Bool = false, to url: URL) throws {
        try write(CountdownPanelView(secondsLeft: secondsLeft, simulation: simulation, pending: pending, onCancel: {}), to: url)
    }

    /// The countdown panel of a given kind (the end action `sleep` among them).
    @MainActor
    public static func renderCountdownPNG(secondsLeft: Int, kind: CountdownKind, simulation: Bool = false, to url: URL) throws {
        try write(CountdownPanelView(secondsLeft: secondsLeft, simulation: simulation, kind: kind, onCancel: {}), to: url)
    }

    /// The Settings window's content.
    @MainActor
    public static func renderSettingsPNG(_ state: SettingsState, to url: URL, colorScheme: ColorScheme = .dark) throws {
        try write(SettingsView(state: state, actions: .noop).environment(\.colorScheme, colorScheme), to: url)
    }

    /// The clock-time chooser of the manual hold, set from `initial`.
    @MainActor
    public static func renderClockChooserPNG(initial: Date, to url: URL, colorScheme: ColorScheme = .dark) throws {
        try write(
            ClockChooserView(initial: initial, onStart: { _ in }, onCancel: {}).environment(\.colorScheme, colorScheme),
            to: url)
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
        }
        return state
    }

    /// The new windows for the same review: the Settings window (defaults, and a filled-in one with
    /// notifications refused by macOS), the clock-time chooser and the countdown panel of the end
    /// action `sleep`, in both languages and both appearances (the panel is always graphite).
    @MainActor
    @discardableResult
    public static func renderWindowsSet(to folder: URL, now: Date = Date()) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []
        var filled = Settings(
            endAction: .sleep, lidHoldCapHours: 0, keepDisplayOn: true, notificationsEnabled: true, notifyWaiting: false,
            notificationsHideNames: true, customAgentNames: ["crush", "my-agent"], extraClaudeRoots: ["~/.claude-work"])
        filled.grace = 300
        let states: [(String, SettingsState)] = [
            ("settings", SettingsState(settings: .defaults, notificationAuthorization: .notDetermined)),
            ("settings-filled", SettingsState(settings: filled, notificationAuthorization: .denied, endActionLocked: true)),
        ]
        for language in Language.allCases {
            try Language.withLanguage(language) {
                for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                    for (stem, state) in states {
                        let url = folder.appending(path: "\(stem)-\(language.rawValue)-\(name).png")
                        try renderSettingsPNG(state, to: url, colorScheme: scheme)
                        written.append(url)
                    }
                    let clock = folder.appending(path: "clock-chooser-\(language.rawValue)-\(name).png")
                    try renderClockChooserPNG(initial: now, to: clock, colorScheme: scheme)
                    written.append(clock)
                }
                let panel = folder.appending(path: "sleep-countdown-panel-\(language.rawValue).png")
                try renderCountdownPNG(secondsLeft: 43, kind: .endAction(.sleep), to: panel)
                written.append(panel)
            }
        }
        return written
    }

    /// Writes the review set to `folder`: every case in both languages and both appearances, the
    /// countdown panel in both languages, an eight-frame strip of the busy popover over two
    /// seconds in each appearance, and a sheet of the menu-bar glyphs. Returns the files written.
    @MainActor
    @discardableResult
    public static func renderReviewSet(to folder: URL, now: Date = Date()) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []
        // The states start on a whole second and are drawn 0.6 s later, so no digit is caught in
        // its afterglow; the strip's frames then cross a second boundary twice.
        let stateTime = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
        let base = stateTime + 0.6
        for language in Language.allCases {
            try Language.withLanguage(language) {
                for reviewCase in ReviewCase.allCases {
                    for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
                        let url = folder.appending(path: "\(reviewCase.rawValue)-\(language.rawValue)-\(name).png")
                        try renderPNG(state(for: reviewCase, now: stateTime), to: url, colorScheme: scheme, now: base)
                        written.append(url)
                    }
                }
                let panel = folder.appending(path: "countdown-panel-\(language.rawValue).png")
                try renderCountdownPNG(secondsLeft: 43, to: panel)
                let blocked = folder.appending(path: "countdown-blocked-panel-\(language.rawValue).png")
                try renderCountdownPNG(secondsLeft: 74, pending: true, to: blocked)
                let simulated = folder.appending(path: "countdown-dry-run-panel-\(language.rawValue).png")
                try renderCountdownPNG(secondsLeft: 9, simulation: true, to: simulated)
                written += [panel, blocked, simulated]
            }
        }
        for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            let url = folder.appending(path: "busy-strip-en-\(name).png")
            try Language.withLanguage(.english) {
                try renderStrip(state: stripState(now: stateTime), from: base, frames: 8, step: 0.25, colorScheme: scheme, to: url)
            }
            written.append(url)
        }
        let glyphs = folder.appending(path: "menu-bar-glyphs.png")
        try write(GlyphSheet(now: base), to: glyphs)
        written.append(glyphs)
        return written
    }

    /// The busy night with one agent started 52 s ago, so the strip shows a time ticking over.
    static func stripState(now: Date) -> PopoverState {
        var state = state(for: .busy, now: now)
        state.sessions[1].children.insert(.init(id: "strip-new", name: "link check", kind: .agent, since: now - 52), at: 0)
        return state
    }

    /// `frames` renders of the popover `step` seconds apart, side by side, each labelled with
    /// its time on the injected clock.
    @MainActor
    static func renderStrip(
        state: PopoverState, from start: Date, frames: Int, step: TimeInterval, colorScheme: ColorScheme, to url: URL
    ) throws {
        let strip = HStack(alignment: .top, spacing: 12) {
            ForEach(0..<frames, id: \.self) { index in
                let now = start + Double(index) * step
                VStack(spacing: 6) {
                    Text(verbatim: String(format: "t + %.2f s", Double(index) * step))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.7))
                    popover(state, colorScheme: colorScheme, now: now)
                }
            }
        }
        .padding(12)
        .background(Color(hex: 0x070C0C))
        try write(strip, to: url)
    }

    @MainActor
    static func popover(_ state: PopoverState, colorScheme: ColorScheme, now: Date) -> some View {
        PopoverView(state: state, actions: .noop)
            .environment(\.colorScheme, colorScheme)
            .environment(\.motionClock, .frozen(at: now))
    }

    @MainActor
    private static func write(_ content: some View, to url: URL) throws {
        Typeface.registerBundledFonts()
        let renderer = ImageRenderer(content: content.environment(\.staticRender, true))
        renderer.scale = scale
        guard let image = renderer.cgImage else { throw PreviewRenderError.renderFailed }
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PreviewRenderError.writeFailed(url.path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PreviewRenderError.writeFailed(url.path) }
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
                        .background(Color(hex: 0x15191B))
                }
            }
        }
        .padding(16)
        .background(Color(hex: 0x070C0C))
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
        .background(light ? Color(hex: 0xF6F7F9) : Color(hex: 0x23252C))
    }
}
