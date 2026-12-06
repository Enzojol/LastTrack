import LastTrackCore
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
