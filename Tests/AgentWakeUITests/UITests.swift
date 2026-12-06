import AgentWakeCore
import AgentWakeUI
import Foundation
import ImageIO
import SwiftUI
import Testing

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
        .appendingPathComponent("agentwake-ui-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let busy = folder.appendingPathComponent("busy.png")
    let empty = folder.appendingPathComponent("empty.png")
    try PreviewRenderer.renderPNG(.sampleBusyNight(), to: busy)
    try PreviewRenderer.renderPNG(.sampleEmpty(), to: empty)

    for url in [busy, empty] {
        let size = try #require(pixelSize(of: url))
        #expect(size.width == 640)  // 320 pt at scale 2
        #expect(size.height > 200)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.count > 2_000)
    }
    // The busy night has a long list, so it is taller than the empty popover.
    let busyHeight = try #require(pixelSize(of: busy)).height
    let emptyHeight = try #require(pixelSize(of: empty)).height
    #expect(busyHeight > emptyHeight)
}

@MainActor
@Test func rendersCountdownPanel() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("agentwake-countdown-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, to: url)
    let size = try #require(pixelSize(of: url))
    #expect(size.width == 640)
}

@MainActor
@Test func barLabelBuildsForEverySymbol() {
    for symbol in [BarSymbol.idle, .working, .shutdownArmed, .heldAwake] {
        _ = BarLabel(state: BarItemState(symbol: symbol, count: symbol == .idle ? nil : 3)).body
    }
}

/// Not a check: when `AGENTWAKE_PREVIEW_DIR` is set, drops the review renders there.
@MainActor
@Test func writesReviewRendersWhenAsked() throws {
    guard let directory = ProcessInfo.processInfo.environment["AGENTWAKE_PREVIEW_DIR"] else { return }
    let folder = URL(fileURLWithPath: directory, isDirectory: true)
    try PreviewRenderer.renderPNG(.sampleBusyNight(), to: folder.appendingPathComponent("agentwake-preview-busy.png"))
    try PreviewRenderer.renderPNG(.sampleEmpty(), to: folder.appendingPathComponent("agentwake-preview-empty.png"))
    try PreviewRenderer.renderCountdownPNG(secondsLeft: 43, to: folder.appendingPathComponent("agentwake-preview-countdown.png"))

    // Stress: long names, many sessions (scroll), permission needed, simulation badge.
    let now = Date()
    var stress = PopoverState.sampleBusyNight(now: now)
    stress.sessions[0].name = "Une session au nom vraiment très long qui ne tiendra jamais sur une ligne"
    stress.sessions[0].children[0].name = "audit:contracts-et-schemas-de-controle-tres-longs"
    for i in 0..<6 {
        stress.sessions.append(
            .init(id: "x\(i)", name: "Session \(i)", since: now - Double(600 + i * 30),
                  children: [.init(id: "c\(i)", name: "agent \(i)", kind: .agent, since: now - 90)]))
    }
    stress.lidAwake = .needsPermission
    stress.shutdown = .countdown(secondsLeft: 43)
    stress.dryRun = true
    stress.power = PowerReadings(onBattery: true, batteryPercent: 12, thermal: .serious, lidClosed: true, sleepDisabled: false)
    try PreviewRenderer.renderPNG(stress, to: folder.appendingPathComponent("agentwake-preview-stress.png"))
    stress.lidAwake = .releasedBattery(percent: 12)
    stress.shutdown = .disarmed
    try PreviewRenderer.renderPNG(stress, to: folder.appendingPathComponent("agentwake-preview-stress2.png"))
}

@Test(arguments: [(0, "Extinction dans 0 seconde"), (1, "Extinction dans 1 seconde"), (2, "Extinction dans 2 secondes")])
func theCountdownIsSpokenWithTheRightPlural(secondsLeft: Int, expected: String) {
    #expect(CountdownPanelView.spokenCountdown(secondsLeft: secondsLeft, pending: false) == expected)
    #expect(CountdownPanelView.spokenCountdown(secondsLeft: 1, pending: true) == "Veille dans 1 seconde")
}
