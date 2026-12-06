import Foundation
import ImageIO
import LastTrackCore
import SwiftUI
import Testing

@testable import LastTrackUI

// The interface of features F1 to F11: what the panel shows for each new state, decided by
// `PanelModel` and `RowMarks`, and the new windows rendering in every language.

private let fontsFolder = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Resources/Fonts", directoryHint: .isDirectory)

// MARK: End action

@Test func theSwitchTitleAndTheThirdBadgeFollowTheEndAction() {
    var state = PopoverState.sampleBusyNight()
    #expect(PanelModel(state).shutdown.title == L10n.current.endActionSwitchTitle(.shutdown))
    #expect(PanelModel(state).badges[2].text == L10n.current.rowShutdown)
    #expect(PanelModel(state).badges[2].kind == .shutdown)
    state.endAction = .sleep
    let model = PanelModel(state)
    #expect(model.shutdown.title == L10n.current.endActionSwitchTitle(.sleep))
    #expect(model.badges[2].text == L10n.current.endActionSelectorLabel(.sleep))
    #expect(model.badges[2].kind == .sleep)
    #expect(model.shutdown.detail == .plain(state.shutdownDetail))
    #expect(model.selector == .init(action: .sleep, locked: false))
}

@Test func theSelectorIsLockedDuringTheCountdown() {
    var state = PopoverState.sampleEmpty()
    state.shutdown = .countdown(secondsLeft: 43)
    state.endActionLocked = true
    #expect(PanelModel(state).selector.locked)
}

// MARK: Manual hold

@Test func aManualHoldShowsItsOwnBadgeWithTheTimeLeft() throws {
    var state = PopoverState.sampleEmpty()
    state.dryRun = true
    state.idleSleepPrevented = true
    state.manualHold = ManualHoldDisplay(endsAt: Date() + 7140, secondsLeft: 7140)
    let model = PanelModel(state)
    let badge = model.badges.first { $0.kind == .manualHold }
    #expect(badge?.text == L10n.current.manualHoldLegend)
    #expect(badge?.active == true)
    #expect(badge?.detail == "1 h 59")
    // Before the dry-run badge, which stays last.
    #expect(model.badges.last?.text == L10n.current.dryRunBadge)
    #expect(model.manualHoldAccessibility == L10n.current.manualHoldAccessibility(remaining: "1 h 59"))
    // With nobody listed, the footer blames the hold, not agents, and the Mac cannot sleep.
    #expect(model.idleSleepLine == L10n.current.manualHoldPreventsSleepLine)
    #expect(model.standby?.canSleep == nil)

    state.manualHold = ManualHoldDisplay(endsAt: nil, secondsLeft: nil)
    #expect(PanelModel(state).badges.first { $0.kind == .manualHold }?.detail == nil)
}

@Test func aManualHoldAloneRunsNoTimeline() {
    var state = PopoverState.sampleEmpty()
    state.manualHold = ManualHoldDisplay(endsAt: Date() + 3600, secondsLeft: 3600)
    // The time left comes with each published state; the popover runs no timer for it.
    #expect(MotionSchedule.popoverInterval(state, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.menuBarInterval(state, reduceMotion: false) == nil)
}

// MARK: Limits, display, notifications

@Test func theLimitsAndTheNewLinesHaveAPlace() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).uncertainLine == nil)
    #expect(PanelModel(state).displayHeldLine == nil)
    #expect(PanelModel(state).notificationHint, "a fresh install offers notifications")

    state.uncertainCount = 2
    state.endAction = .sleep
    state.displayHeld = true
    state.showsNotificationHint = false
    state.lidAwake = .releasedTimeLimit
    let model = PanelModel(state)
    #expect(model.uncertainLine == L10n.current.uncertainDisplayLine(2, action: .sleep))
    #expect(model.displayHeldLine == L10n.current.displayHeldLine)
    #expect(!model.notificationHint)
    #expect(model.lid.detail == .plain(L10n.current.lidAwakeDetail(.releasedTimeLimit)))
    #expect(model.lid.indicator == .standby)
    #expect(model.standby?.canSleep == nil, "the display kept on means the Mac is not idle")
}

// MARK: Rows

@Test func rowsCarryTheirToolProfileAndSourceOnlyWhenItTellsThemApart() {
    var state = PopoverState.sampleEmpty()
    let codex = PopoverState.SessionRow(
        id: "c", name: "billing", since: Date(), pid: 5120, cwd: "/tmp/billing", kind: .codex, source: .rollout,
        profile: nil)
    let process = PopoverState.SessionRow(id: "process-7", name: "gemini", since: Date(), pid: 7, kind: .other, source: .process)
    let work = PopoverState.SessionRow(id: "w", name: "Audit", since: Date(), pid: 8, profile: ".claude-work")

    var marks = RowMarks(session: codex, in: state)
    #expect(marks.badge == nil && marks.profile == nil)
    #expect(RowMarks(session: process, in: state).noteLines == [L10n.current.processOnlyNote], "always said")

    state.showsToolBadges = true
    marks = RowMarks(session: codex, in: state)
    #expect(marks.badge == L10n.current.agentKindBadge(.codex))
    #expect(marks.spoken("billing, working for 1 min") == "billing, working for 1 min, \(L10n.current.agentKindName(.codex))")
    #expect(RowMarks(session: work, in: state).profile == nil)

    state.showsProfiles = true
    let workMarks = RowMarks(session: work, in: state)
    #expect(workMarks.profile == ".claude-work")
    #expect(workMarks.spoken("Audit").contains(L10n.current.profileAccessibility(".claude-work")))
    let waiting = PopoverState.WaitingRow(id: "x", name: "x", since: Date(), kind: .codex, profile: nil)
    #expect(RowMarks(waiting: waiting, in: state).noteLines.isEmpty)
}

@Test func aToolAndAFolderShareOneShortMarkSoTheNameKeepsTheRoom() throws {
    var state = PopoverState.sampleEmpty()
    state.showsToolBadges = true
    state.showsProfiles = true
    let badge = L10n.current.agentKindBadge(.claudeCode)
    func mark(_ profile: String?) -> String? {
        RowMarks(session: PopoverState.SessionRow(id: "r", name: "Portfolio redesign", since: Date(), pid: 8, profile: profile), in: state).shown
    }
    #expect(mark(".claude-work") == "\(badge) · work")
    #expect(mark(".claude") == badge, "the default folder adds nothing")
    #expect(mark(nil) == badge)
    let long = try #require(mark(".claude-client-acme-corporation"))
    #expect(long.count == RowMarks.maxMarkLength && long.hasSuffix("…") && long.hasPrefix("\(badge) · client"))

    state.showsToolBadges = false
    #expect(mark(".claude-work") == ".claude-work", "folders alone keep their full name")
    #expect(mark(".claude-client-acme-corporation")?.count == RowMarks.maxMarkLength)
}

@Test func theRowTooltipNamesTheProjectFolder() {
    #expect(RowMarks.tooltip(name: "Audit", cwd: "") == "Audit")
    let tip = RowMarks.tooltip(name: "Audit", cwd: NSHomeDirectory() + "/Code/audit")
    #expect(tip == "Audit\n~/Code/audit")
}

// MARK: Settings window and clock chooser

@Test func theNumberKeysStepSnapAndStayInRange() {
    #expect(ConfigStep.next(120, key: .grace, up: true) == 150)
    #expect(ConfigStep.next(125, key: .grace, up: true) == 150, "snaps to the step")
    #expect(ConfigStep.next(125, key: .grace, up: false) == 120)
    #expect(ConfigStep.next(0, key: .grace, up: false) == 0)
    #expect(ConfigStep.next(3600, key: .grace, up: true) == 3600)
    #expect(ConfigStep.next(15, key: .batteryFloor, up: true) == 20)
    #expect(ConfigStep.next(95, key: .batteryFloor, up: true) == 95)
    #expect(ConfigStep.next(0, key: .lidHoldCapHours, up: true) == 1)
    #expect(ConfigStep.next(600, key: .waitingPatience, up: false) == 540)
    // Every step gives a value the setting accepts.
    for key in ConfigKey.allCases {
        guard case .number(let value) = key.defaultValue else { continue }
        for up in [true, false] {
            #expect((try? ConfigAssignment(key, .number(ConfigStep.next(value, key: key, up: up)))) != nil, "\(key)")
        }
    }
}

@Test func theSettingsStateSaysWhatMacOSSays() {
    var state = SettingsState(settings: .defaults, notificationAuthorization: .notDetermined)
    #expect(state.notificationStatusLine == ConfigKey.notifications.help)
    #expect(!state.notificationsRefused)
    state.notificationAuthorization = .denied
    #expect(!state.notificationsRefused, "only said once notifications are on")
    state.settings.notificationsEnabled = true
    #expect(state.notificationsRefused)
    state.notificationAuthorization = .authorized
    #expect(state.notificationStatusLine == L10n.current.notificationAuthorizationStatus(.authorized))
    #expect(!state.notificationsRefused)
}

@Test func theClockChooserStartsOnTheNextFiveMinutesAndAimsAtTheNextOccurrence() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let at = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 22, minute: 41)))
    #expect(ClockChooserView.rounded(at, calendar: calendar) == (22, 45))
    let late = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 23, minute: 57)))
    #expect(ClockChooserView.rounded(late, calendar: calendar) == (0, 0))

    guard case .until(let morning)? = ClockChooserView.span(hour: 7, minute: 30, after: at, calendar: calendar) else {
        Issue.record("no span")
        return
    }
    #expect(morning.timeIntervalSince(at) == (8 * 60 + 49) * 60, "tomorrow 07:30")
    #expect(ManualHoldSpan.until(morning).hold(startingAt: at) != nil, "within the 24 h the hold accepts")
    #expect(ClockChooserView.span(hour: 25, minute: 0, after: at, calendar: calendar) == nil)
}

// MARK: Faces and rendering

/// The new words drawn on the display and printed on the plates, in every language.
@Test(arguments: Language.allCases)
func theFacesDrawEveryNewString(language: Language) throws {
    Typeface.register(folder: fontsFolder)
    try #require(Typeface.dot.isAvailable && Typeface.label.isAvailable)
    Language.withLanguage(language) {
        let s = L10n.current
        var dots = [s.processOnlyNote, s.listEmpty, "12:30", "?"]
        for count in [1, 2] { for action in EndAction.allCases { dots.append(s.uncertainDisplayLine(count, action: action)) } }
        dots += [s.sleepCountdownSubtitle(dryRun: false), s.sleepCountdownSubtitle(dryRun: true)]
        for key in ConfigKey.allCases { dots.append(s.configValueText(key, key.defaultValue)) }
        var print = [
            s.manualHoldLegend.uppercased(), s.notificationHint, s.notificationHintAction, s.displayHeldLine,
            s.manualHoldPreventsSleepLine, s.settingsWindowTitle.uppercased(), s.notificationsRefusedLine, s.addEntry,
            s.removeEntry, s.manualHoldClockPrompt.uppercased(), s.manualHoldClockConfirm, s.lidAwakeDetail(.releasedTimeLimit),
        ]
        for action in EndAction.allCases {
            print += [s.endActionSwitchTitle(action), s.endActionSelectorLabel(action)]
            for display in [ShutdownDisplay.disarmed, .waitingForAgent, .armed(grace: 120), .countdown(secondsLeft: 43)] {
                print.append(s.endActionDetail(display, action: action))
            }
        }
        for kind in AgentKind.allCases { print.append(s.agentKindBadge(kind)) }
        for section in ConfigSection.allCases { print.append(section.title) }
        for key in ConfigKey.allCases { print += [key.title, key.help, s.configEntryPlaceholder(key)].compactMap { $0 } }
        for authorization in NotificationAuthorization.allCases { print.append(s.notificationAuthorizationStatus(authorization)) }
        for language in [Language?.none, .english, .french] { print.append(s.languageChoiceName(language)) }
        for text in dots {
            #expect(Typeface.dot.missingCharacters(in: text).isEmpty, "Doto lacks \(Typeface.dot.missingCharacters(in: text)) in “\(text)”")
        }
        for text in print {
            #expect(Typeface.label.missingCharacters(in: text).isEmpty, "Barlow lacks \(Typeface.label.missingCharacters(in: text)) in “\(text)”")
        }
        // Nothing new is set below the 10 pt floor either: `noFontIsSmallerThanTenPoints` reads every
        // source file of the module, these included.
    }
}

private func pixels(of url: URL) throws -> Data {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return try #require(image.dataProvider?.data) as Data
}

private func pixelHeight(of url: URL) throws -> Int {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    return try #require(properties[kCGImagePropertyPixelHeight] as? Int)
}

@MainActor
@Test func theNewWindowsRenderInBothLanguagesAndAppearances() async throws {
    Typeface.register(folder: fontsFolder)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-windows-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = try await PreviewRenderer.renderWindowsSet(to: folder, now: Date(timeIntervalSinceReferenceDate: 800_000_000))
    #expect(files.count == Language.allCases.count * (2 * 3 + 1))
    #expect(try pixels(of: folder.appending(path: "settings-en-light.png")) != pixels(of: folder.appending(path: "settings-en-dark.png")))
    #expect(try pixels(of: folder.appending(path: "settings-en-dark.png")) != pixels(of: folder.appending(path: "settings-fr-dark.png")))
    // The filled-in window has list entries and the refusal line: it is taller.
    #expect(try pixelHeight(of: folder.appending(path: "settings-filled-en-dark.png")) > pixelHeight(of: folder.appending(path: "settings-en-dark.png")))
}

@MainActor
@Test func theSleepCountdownPanelIsWordedForSleep() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-sleep-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let shutdown = folder.appending(path: "shutdown.png"), sleep = folder.appending(path: "sleep.png")
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, kind: .endAction(.shutdown), to: shutdown)
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, kind: .endAction(.sleep), to: sleep)
    #expect(try pixels(of: shutdown) != pixels(of: sleep))
    let view = CountdownPanelView(secondsLeft: 3, kind: .endAction(.sleep), onCancel: {})
    #expect(!view.pending, "the end action's own countdown, not the follow-up")
}

@MainActor
@Test func theNewReviewStatesHaveWhatTheyShow() {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    typealias Case = PreviewRenderer.ReviewCase
    #expect(PreviewRenderer.state(for: .mixedTools, now: now).showsToolBadges)
    #expect(Set(PreviewRenderer.state(for: .mixedTools, now: now).sessions.map(\.kind)) == Set(AgentKind.allCases))
    #expect(PreviewRenderer.state(for: .profiles, now: now).showsProfiles)
    #expect(PreviewRenderer.state(for: .manualHold, now: now).manualHold != nil)
    #expect(PreviewRenderer.state(for: .capReleased, now: now).lidAwake == .releasedTimeLimit)
    #expect(PreviewRenderer.state(for: .sleepSelected, now: now).endAction == .sleep)
    // Only its own case shows the notification offer, so the older renders keep their look.
    for reviewCase in Case.allCases {
        #expect(PreviewRenderer.state(for: reviewCase, now: now).showsNotificationHint == (reviewCase == .notificationHint))
    }
}
