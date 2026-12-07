import LastTrackCore
import AppKit
import Foundation
import ImageIO
import SwiftUI
import Testing

@testable import LastTrackUI

@MainActor
@Test func popoverBuildsFromBothSamples() {
    let busy = PopoverView(state: .sampleBusyNight(), actions: .noop)
    let empty = PopoverView(state: .sampleEmpty(), actions: .noop)

    #expect(busy.state.agentCount > 0)
    #expect(empty.state.isEmpty)
    _ = busy.body
    _ = empty.body
}

private func pixelSize(of url: URL) -> (width: Int, height: Int)? {
    guard
        let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int,
        let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return (width, height)
}

@MainActor
@Test func rendersBothSamplesToPNG() throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("lasttrack-ui-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let busy = folder.appendingPathComponent("busy.png")
    let empty = folder.appendingPathComponent("empty.png")
    try PreviewRenderer.renderPNG(.sampleBusyNight(), to: busy)
    try PreviewRenderer.renderPNG(.sampleEmpty(), to: empty)

    // The panel's width and the stage's margin on each side, at the renderer's scale.
    let stagedWidth = Int((Metrics.panelWidth + 2 * Stage.margin) * PreviewRenderer.scale)
    for url in [busy, empty] {
        let size = try #require(pixelSize(of: url))
        #expect(size.width == stagedWidth)
        #expect(size.height > 200)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.count > 2_000)
    }
    // The busy night has a long list, so it is taller than the empty popover.
    let busyHeight = try #require(pixelSize(of: busy)).height
    let emptyHeight = try #require(pixelSize(of: empty)).height
    #expect(busyHeight > emptyHeight)
}

/// The longest English power line ("Power adapter · charge unreadable · temperature critical")
/// does not fit in 320 pt: the popover grows by a line rather than cutting the reading off.
@MainActor
@Test func theLongestPowerLineWrapsInsteadOfBeingCut() throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("lasttrack-power-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let short = PopoverState.sampleEmpty()
    var long = short
    long.power = PowerReadings(
        onBattery: false, batteryPercent: nil, thermal: .critical, lidClosed: false, sleepDisabled: false, batteryUnreadable: true)
    let shortURL = folder.appendingPathComponent("short.png")
    let longURL = folder.appendingPathComponent("long.png")
    try Language.withLanguage(.english) {
        try PreviewRenderer.renderPNG(short, to: shortURL)
        try PreviewRenderer.renderPNG(long, to: longURL)
    }
    let shortHeight = try #require(pixelSize(of: shortURL)).height
    let longHeight = try #require(pixelSize(of: longURL)).height
    #expect(longHeight > shortHeight)
}

@MainActor
@Test func rendersCountdownPanel() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-countdown-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, to: url)
    let size = try #require(pixelSize(of: url))
    // The alert at its own width, the stage's margin on each side.
    #expect(size.width >= Int((Metrics.alertWidth + 2 * Stage.margin) * PreviewRenderer.scale))
}

@MainActor
@Test func barLabelBuildsForEverySymbol() {
    for symbol in [BarSymbol.idle, .working, .shutdownArmed, .heldAwake] {
        var state = PopoverState.sampleBusyNight()
        state.bar = BarItemState(symbol: symbol, count: symbol == .idle ? nil : 3)
        _ = BarLabel(state: state).body
    }
}

/// Not a check: when `LASTTRACK_PREVIEW_DIR` is set, drops the stress renders there, one set per
/// language (`lasttrack-preview-busy-fr.png`...). The full review set is
/// `LastTrackApp --render-review <folder>`.
@MainActor
@Test(arguments: Language.allCases)
func writesReviewRendersWhenAsked(language: Language) throws {
    guard let directory = ProcessInfo.processInfo.environment["LASTTRACK_PREVIEW_DIR"] else { return }
    try Language.withLanguage(language) {
        try writeReviewRenders(to: URL(fileURLWithPath: directory, isDirectory: true), suffix: "-\(language.rawValue)")
    }
}

@MainActor
private func writeReviewRenders(to folder: URL, suffix: String) throws {
    try PreviewRenderer.renderPNG(.sampleBusyNight(), to: folder.appendingPathComponent("lasttrack-preview-busy\(suffix).png"))
    try PreviewRenderer.renderPNG(.sampleEmpty(), to: folder.appendingPathComponent("lasttrack-preview-empty\(suffix).png"))
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, to: folder.appendingPathComponent("lasttrack-preview-countdown\(suffix).png"))

    // Stress: long names, many sessions (scroll), permission needed, simulation badge.
    let now = Date()
    var stress = PopoverState.sampleBusyNight(now: now)
    stress.sessions[0].name = "A session with a really long name that will never fit on one line"
    stress.sessions[0].children[0].name = "audit:very-long-control-contracts-and-schemas"
    for i in 0..<6 {
        stress.sessions.append(
            .init(id: "x\(i)", name: "Session \(i)", since: now - Double(600 + i * 30),
                  children: [.init(id: "c\(i)", name: "agent \(i)", kind: .agent, since: now - 90)]))
    }
    stress.lidAwake = .needsPermission
    stress.shutdown = .countdown(secondsLeft: 43)
    stress.dryRun = true
    stress.power = PowerReadings(onBattery: true, batteryPercent: 12, thermal: .serious, lidClosed: true, sleepDisabled: false)
    try PreviewRenderer.renderPNG(stress, to: folder.appendingPathComponent("lasttrack-preview-stress\(suffix).png"))
    stress.lidAwake = .releasedBattery(percent: 12)
    stress.shutdown = .disarmed
    try PreviewRenderer.renderPNG(stress, to: folder.appendingPathComponent("lasttrack-preview-stress2\(suffix).png"))

    // The longest power line: on the adapter, charge unreadable, temperature critical.
    var longPower = PopoverState.sampleBusyNight(now: now)
    longPower.power = PowerReadings(
        onBattery: false, batteryPercent: nil, thermal: .critical, lidClosed: false, sleepDisabled: false, batteryUnreadable: true)
    try PreviewRenderer.renderPNG(longPower, to: folder.appendingPathComponent("lasttrack-preview-power\(suffix).png"))
}

@MainActor
@Test(arguments: [
    (0, "Shutting down in 0 seconds", "Extinction dans 0 seconde"),
    (1, "Shutting down in 1 second", "Extinction dans 1 seconde"),
    (2, "Shutting down in 2 seconds", "Extinction dans 2 secondes"),
])
func theCountdownIsSpokenWithTheRightPlural(secondsLeft: Int, english: String, french: String) {
    #expect(CountdownPanelView.spokenCountdown(secondsLeft: secondsLeft, pending: false) == english)
    #expect(CountdownPanelView.spokenCountdown(secondsLeft: 1, pending: true) == "Sleeping in 1 second")
    Language.withLanguage(.french) {
        #expect(CountdownPanelView.spokenCountdown(secondsLeft: secondsLeft, pending: false) == french)
        #expect(CountdownPanelView.spokenCountdown(secondsLeft: 1, pending: true) == "Veille dans 1 seconde")
    }
}

// MARK: Review sets

/// The decoded pixels of a PNG.
func pixels(of url: URL) throws -> Data {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return try #require(image.dataProvider?.data) as Data
}

func pixelHeight(of url: URL) throws -> Int {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    return try #require(properties[kCGImagePropertyPixelHeight] as? Int)
}

/// Bytes that differ by more than the rasterizer's noise (two levels); every byte when the sizes differ.
func visiblyDifferentBytes(_ a: Data, _ b: Data) -> Int {
    guard a.count == b.count else { return max(a.count, b.count) }
    return zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 2 ? 1 : 0) }
}

@MainActor
@Test func everyReviewCaseRendersInBothLanguagesAndAppearances() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = try await PreviewRenderer.renderReviewSet(to: folder, now: Date(timeIntervalSinceReferenceDate: 800_000_000))
    // Per case: two languages, two appearances. Then per language the four countdown alerts, per
    // appearance the frames of the busy panel and the controls probe, and one sheet of glyphs.
    let perCase = PreviewRenderer.ReviewCase.allCases.count * Language.allCases.count * 2
    let alerts = Language.allCases.count * 4
    #expect(files.count == perCase + alerts + 2 + 1 + 2)
    for file in files {
        #expect(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent)")
    }
    // Light and dark differ (the backdrop and the panel), English and French differ (the words).
    #expect(try pixels(of: folder.appending(path: "busy-en-light.png")) != pixels(of: folder.appending(path: "busy-en-dark.png")))
    #expect(try pixels(of: folder.appending(path: "busy-en-dark.png")) != pixels(of: folder.appending(path: "busy-fr-dark.png")))
}

@MainActor
@Test func theSameInstantRendersTheSameFrame() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-frames-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let state = PreviewRenderer.state(for: .busy, now: start)
    let a = folder.appending(path: "a.png"), b = folder.appending(path: "b.png"), c = folder.appending(path: "c.png")
    try Language.withLanguage(.english) {
        try PreviewRenderer.renderPNG(state, to: a, now: start + 0.6)
        try PreviewRenderer.renderPNG(state, to: b, now: start + 0.6)
        try PreviewRenderer.renderPNG(state, to: c, now: start + 1.1)
    }
    // Two renders of one instant have come out with a few hundred bytes one level apart (the
    // rasterizer's own noise), never more: "the same frame" allows that, and nothing visible.
    #expect(try visiblyDifferentBytes(pixels(of: a), pixels(of: b)) == 0)
    // The level bars move between the two instants, unless the system's Reduce Motion is on: the
    // bars then stand still (`Motion.stillLevels`) and the two frames match. A virtual machine
    // image may have it on, so the test holds on both kinds of machine. That the levels differ
    // between the two instants is checked without rendering in MotionTests.
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let pixelsA = try pixels(of: a)
    let pixelsC = try pixels(of: c)
    let moved = visiblyDifferentBytes(pixelsA, pixelsC)
    let comment = "Reduce Motion \(reduceMotion ? "on" : "off"); bytes visibly different between +0.6 s and +1.1 s: \(moved); "
        + "frame sizes \(pixelsA.count) and \(pixelsC.count) bytes"
    if reduceMotion {
        #expect(moved == 0, "the bars stand still with Reduce Motion on, so the frames match: \(comment)")
    } else {
        #expect(moved > 0, "the level bars moved: \(comment)")
    }
}

@MainActor
@Test func theCountdownPanelHasEveryVariant() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-panel-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var outputs: [Data] = []
    for (pending, simulation) in [(false, false), (true, false), (false, true)] {
        let url = folder.appending(path: "\(pending)-\(simulation).png")
        try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, pending: pending, simulation: simulation, to: url)
        outputs.append(try pixels(of: url))
    }
    #expect(Set(outputs).count == 3)
}

@MainActor
@Test func theReviewStatesHaveWhatTheyShow() {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    typealias Case = PreviewRenderer.ReviewCase
    #expect(PreviewRenderer.state(for: .mixedTools, now: now).showsToolBadges)
    #expect(Set(PreviewRenderer.state(for: .mixedTools, now: now).sessions.map(\.kind)) == Set(AgentKind.allCases))
    #expect(PreviewRenderer.state(for: .profiles, now: now).showsProfiles)
    #expect(PreviewRenderer.state(for: .manualHold, now: now).manualHold != nil)
    #expect(PreviewRenderer.state(for: .capReleased, now: now).lidAwake == .releasedTimeLimit)
    #expect(PreviewRenderer.state(for: .sleepSelected, now: now).endAction == .sleep)
    // The warning lines and the sleep wording that had never been drawn.
    #expect(PreviewRenderer.state(for: .permissionProblem, now: now).privilegeInstallLine != nil)
    let older = PreviewRenderer.state(for: .olderRule, now: now)
    #expect(older.olderRuleLine != nil && PanelModel(older).olderRuleLine != nil)
    #expect(PreviewRenderer.state(for: .loginRefused, now: now).loginItemLine == L10n.current.loginItemRefusedLine)
    let instead = PreviewRenderer.state(for: .sleepInstead, now: now)
    #expect(instead.endAction == .shutdown && instead.endActionWillSleep)
    #expect(instead.shutdownDetail.contains("sleeps") && !instead.shutdownDetail.contains("shuts down"))
    #expect(instead.automationConsentLine != nil)
    let insteadCountdown = PreviewRenderer.state(for: .sleepInsteadCountdown, now: now)
    #expect(insteadCountdown.countdownKind == .endAction(.sleep))
    #expect(insteadCountdown.automationConsentLine == AutomationConsent.notGrantedWarning)
    #expect(insteadCountdown.shutdownDetail == "going to sleep in 43 s")
    // Only its own case shows the notification offer, so the older renders keep their look.
    for reviewCase in Case.allCases {
        #expect(PreviewRenderer.state(for: reviewCase, now: now).showsNotificationHint == (reviewCase == .notificationHint))
    }
}
