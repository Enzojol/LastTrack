import Foundation
import LastTrackCore
import SwiftUI
import Testing

@testable import LastTrackUI

// The Settings window, the clock chooser and the countdown alert.

// MARK: Settings and clock chooser

@Test func theSettingsCapturesTogetherShowEverySectionOnce() {
    let shown = PreviewRenderer.settingsCaptureSections.flatMap { $0 }
    #expect(shown == ConfigSection.allCases)
}

@Test func theNumberKeysStepSnapAndStayInRange() {
    #expect(ConfigStep.next(120, key: .grace, up: true) == 150)
    #expect(ConfigStep.next(125, key: .grace, up: true) == 150, "snaps to the step")
    #expect(ConfigStep.next(125, key: .grace, up: false) == 120)
    #expect(ConfigStep.next(0, key: .grace, up: false) == 0)
    #expect(ConfigStep.next(3600, key: .grace, up: true) == 3600)
    #expect(ConfigStep.next(15, key: .batteryFloor, up: true) == 20)
    #expect(ConfigStep.next(95, key: .batteryFloor, up: true) == 95)
    #expect(ConfigStep.next(10, key: .batteryFloor, up: false) == 5)
    #expect(ConfigStep.next(5, key: .batteryFloor, up: false) == 5, "the floor never steps down to 0")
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

// MARK: Rendering

@MainActor
@Test func theWindowsRenderInBothLanguagesAndAppearances() async throws {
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

@Test func theEndActionRowSaysActionUnderItsSectionHeaderAndTheValuesReadInTitleCase() {
    for strings: any Localization in [English(), French()] {
        #expect(strings.endActionRowLabel == "Action")
        #expect(strings.endActionRowLabel != strings.configTitle(.endAction))
        for action in EndAction.allCases {
            let label = strings.endActionSelectorLabel(action)
            #expect(label.first?.isUppercase == true, "\(label)")
        }
        #expect(strings.languageChoiceName(nil).first?.isUppercase == true)
    }
}

@Test func theFrenchHelpKeepsNumbersWithTheirUnitsAndColons() {
    let french = French()
    let space = FrenchTypography.noBreakSpace
    #expect(french.configHelp(.grace)?.contains("60" + space + "s") == true)
    #expect(french.configHelp(.lidHoldCapHours)?.contains("(0" + space + ":" + space + "sans" + space + "limite)") == true)
    #expect(french.configHelp(.extraClaudeRoots)?.contains("\(Settings.maxExtraClaudeRoots)" + space + "au") == true)
    // No digit is left apart from its colon or unit by an ordinary space.
    for key in ConfigKey.allCases {
        let text = french.configHelp(key) ?? ""
        #expect(!text.contains(/\d [:s%]/), "\(key): \(text)")
    }
}

@Test func theAlertsMarginHoldsItsWholeShadow() {
    #expect(Metrics.alertMargin >= 2 * Metrics.alertShadowRadius + Metrics.alertShadowOffset)
    #expect(CountdownPanelView.width == Metrics.alertWidth + 2 * Metrics.alertMargin)
}
