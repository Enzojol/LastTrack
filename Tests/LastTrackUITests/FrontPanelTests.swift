import Foundation
import ImageIO
import LastTrackCore
import SwiftUI
import Testing

@testable import LastTrackUI

// MARK: Fonts

/// The checkout's `Resources/Fonts`, found from this file.
private let fontsFolder = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Resources/Fonts", directoryHint: .isDirectory)

private func registerFonts() {
    Typeface.register(folder: fontsFolder)
}

@Test func everyFontFileShipsWithItsLicence() throws {
    for name in Typeface.fileNames {
        #expect(FileManager.default.fileExists(atPath: fontsFolder.appending(path: name).path), "\(name) missing")
    }
    for licence in ["Doto-OFL.txt", "BarlowSemiCondensed-OFL.txt", "Michroma-OFL.txt"] {
        let text = try String(contentsOf: fontsFolder.appending(path: licence), encoding: .utf8)
        #expect(text.contains("SIL Open Font License, Version 1.1"), "\(licence)")
    }
}

@Test func theBundledFacesRegister() {
    registerFonts()
    #expect(Typeface.dot.isAvailable)
    #expect(Typeface.label.isAvailable)
    #expect(Typeface.wide.isAvailable)
    // The dot face is the variable font, set to full roundness.
    let font = Typeface.dot.ctFont(size: 14, weight: 700)
    #expect(font.map { CTFontCopyFamilyName($0) as String } == "Doto")
    // Each Barlow weight resolves to its own cut.
    let regular = Typeface.label.ctFont(size: 12, weight: 400).map { CTFontCopyPostScriptName($0) as String }
    let semibold = Typeface.label.ctFont(size: 12, weight: 600).map { CTFontCopyPostScriptName($0) as String }
    #expect(regular == "BarlowSemiCondensed-Regular")
    #expect(semibold == "BarlowSemiCondensed-SemiBold")
}

@Test func eachFontComesFromItsOwnFile() throws {
    registerFonts()
    // Made from the file's descriptor, never matched by family name: under concurrent lookups
    // CoreText's family matching can answer a system face for a family it has just registered.
    let cases: [(Typeface, Int, String)] = [
        (.dot, 700, "Doto-Variable.ttf"), (.label, 400, "BarlowSemiCondensed-Regular.ttf"),
        (.label, 500, "BarlowSemiCondensed-Medium.ttf"), (.label, 600, "BarlowSemiCondensed-SemiBold.ttf"),
        (.wide, 400, "Michroma-Regular.ttf"),
    ]
    for (face, weight, file) in cases {
        let font = try #require(face.ctFont(size: 13, weight: weight))
        let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
        #expect(url?.lastPathComponent == file, "\(face) \(weight)")
    }
}

/// Every string the display sets in dots, in every language.
private func displayStrings() -> [String] {
    let s = L10n.current
    var strings = [
        s.nobodyAtWork, s.waitingForYou, s.suspended, s.countdownTitle(pending: false), s.countdownTitle(pending: true),
        s.countdownSubtitle(pending: false, dryRun: false), s.countdownSubtitle(pending: false, dryRun: true),
        s.countdownSubtitle(pending: true, dryRun: false), s.standbyCanSleep, s.standbyInvite, "s", "min", "h",
    ]
    for count in [0, 1, 2, 12] {
        strings += [s.agentsAtWork(count), s.moreChildren(count), s.backgroundCommands(count), s.idleCommands(count)]
    }
    for sessions in [1, 2] {
        // The headline is drawn in two parts, split at " · ".
        strings += s.waitingHoldHeadline(sessions: sessions, remaining: "7 min").components(separatedBy: " · ")
    }
    return strings
}

/// Every string printed on the plate, the strip and the legends.
private func printStrings() -> [String] {
    let s = L10n.current
    var strings = [
        s.shutdownSwitchTitle, s.lidAwakeSwitchTitle, s.cancel, s.agentsSection.uppercased(), s.rowLidClosed.uppercased(),
        s.rowShutdown.uppercased(), s.dryRunBadge.uppercased(), s.lidAwakeAlwaysSuffix, s.stuckLine, s.stuckResetAction,
        s.stuckReinstallAction, s.consentRequested, s.consentDenied, s.controlSocketUnavailable,
        s.idleSleepDetail(.holding), SlideSwitch.offPrint, SlideSwitch.onPrint,
        s.waitingHoldShutdownDetail(remaining: "7 min", grace: "2 min"),
        s.pendingSleepDetail(secondsLeft: 74, resetFailed: false), s.pendingSleepDetail(secondsLeft: 74, resetFailed: true),
    ]
    let shutdown: [ShutdownDisplay] = [.disarmed, .waitingForAgent, .armed(grace: 120), .armed(grace: 90), .countdown(secondsLeft: 43)]
    strings += shutdown.map(s.shutdownDetail)
    let lid: [LidAwakeState] = [.off, .needsPermission, .ready, .holding, .releasedBattery(percent: 12), .releasedBattery(percent: nil), .releasedThermal, .releasedTimeLimit]
    strings += lid.map(s.lidAwakeDetail)
    for thermal in [ThermalLevel.nominal, .fair, .serious, .critical] {
        strings.append(s.powerSummary(onBattery: true, percent: 56, unreadable: false, thermal: thermal))
        strings.append(s.powerSummary(onBattery: false, percent: nil, unreadable: true, thermal: thermal))
    }
    return strings
}

@Test(arguments: Language.allCases)
func theDotFaceDrawsEveryDisplayString(language: Language) throws {
    registerFonts()
    try #require(Typeface.dot.isAvailable)
    Language.withLanguage(language) {
        for text in displayStrings() {
            #expect(Typeface.dot.missingCharacters(in: text).isEmpty, "Doto lacks \(Typeface.dot.missingCharacters(in: text)) in “\(text)”")
        }
    }
}

@Test(arguments: Language.allCases)
func thePrintFaceDrawsEveryPrintedString(language: Language) throws {
    registerFonts()
    try #require(Typeface.label.isAvailable)
    Language.withLanguage(language) {
        for text in printStrings() {
            #expect(Typeface.label.missingCharacters(in: text).isEmpty, "Barlow lacks \(Typeface.label.missingCharacters(in: text)) in “\(text)”")
        }
    }
}

@Test func frenchTypographyIsInTheDotFace() throws {
    registerFonts()
    try #require(Typeface.dot.isAvailable)
    // Accents, the typographic apostrophe, guillemets and the no-break space of the French table.
    let sample = "éèêëàâçùûüîïôœÉÈÀÇ’«»\u{00A0}·"
    #expect(Typeface.dot.covers(sample))
    #expect(Typeface.label.covers(sample))
    let french = Language.withLanguage(.french) { L10n.current.powerSummary(onBattery: true, percent: 56, unreadable: false, thermal: .nominal) }
    #expect(french.contains("\u{00A0}%"))
    #expect(Typeface.dot.covers(french))
}

@Test func aNameTheDotFaceCannotDrawFallsBackWhole() throws {
    registerFonts()
    try #require(Typeface.dot.isAvailable)
    #expect(!Typeface.dot.covers("会計 refactor"))
    #expect(!Typeface.dot.covers("Ship it 🚀"))
    #expect(Typeface.dot.covers("Checkout refactor"))
}

@Test func missingFacesFallBackWithoutFailing() {
    // A face that is not registered reports no missing glyph and still gives a font.
    let unknown = "\u{E000}"
    _ = Typeface.dot.font(for: unknown, size: 14, weight: 700)
    _ = Typeface.label.fallback(size: 12, weight: 400)
}

/// The board's floor for text: nothing in the interface is set below 10 pt.
@Test func noFontIsSmallerThanTenPoints() throws {
    let sources = fontsFolder.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
    let folders = ["LastTrackUI", "LastTrackApp"].map { sources.appending(path: $0) }
    let pattern = try Regex(#"(?:size|unitSize):\s*([0-9]+(?:\.[0-9]+)?)"#)
    for folder in folders {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            for match in text.matches(of: pattern) {
                let value = Double(text[match.output[1].range!]) ?? 0
                #expect(value >= 10, "\(name): size \(value)")
            }
        }
    }
}

// MARK: Motion

@Test func nothingTicksWhileNobodyWorks() {
    let empty = PopoverState.sampleEmpty()
    for visible in [true, false] {
        for reduce in [true, false] {
            #expect(MotionSchedule.popoverInterval(empty, visible: visible, reduceMotion: reduce) == nil)
            #expect(MotionSchedule.levelsInterval(empty, visible: visible, reduceMotion: reduce) == nil)
            #expect(MotionSchedule.menuBarInterval(empty, reduceMotion: reduce) == nil)
        }
    }
    // Armed, lid held, or a countdown with nobody at work: still no timeline in the popover or
    // the menu bar (the countdown panel has its own, while it is on screen).
    var armed = empty
    armed.shutdown = .countdown(secondsLeft: 43)
    armed.lidAwake = .holding
    #expect(MotionSchedule.popoverInterval(armed, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.levelsInterval(armed, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.menuBarInterval(armed, reduceMotion: false) == nil)

    // Someone waiting for you, nobody at work: the times tick, the bars stay still.
    var waiting = empty
    waiting.waiting = [.init(id: "w", name: "API client", since: Date() - 60)]
    #expect(MotionSchedule.popoverInterval(waiting, visible: true, reduceMotion: false) == 1)
    #expect(MotionSchedule.levelsInterval(waiting, visible: true, reduceMotion: false) == nil)
}

@Test func aClosedPopoverRunsNoTimelineAndTheGlyphAtMostOnceASecond() {
    let busy = PopoverState.sampleBusyNight()
    #expect(MotionSchedule.popoverInterval(busy, visible: false, reduceMotion: false) == nil)
    #expect(MotionSchedule.popoverInterval(busy, visible: true, reduceMotion: false) == 1)
    #expect(MotionSchedule.popoverInterval(busy, visible: true, reduceMotion: true) == 1)
    #expect(MotionSchedule.levelsInterval(busy, visible: false, reduceMotion: false) == nil)
    #expect(MotionSchedule.levelsInterval(busy, visible: true, reduceMotion: false) == 1.0 / 7)
    #expect(MotionSchedule.levelsInterval(busy, visible: true, reduceMotion: true) == nil)
    let glyph = MotionSchedule.menuBarInterval(busy, reduceMotion: false)
    #expect(glyph != nil && glyph! >= 1)
    #expect(MotionSchedule.menuBarInterval(busy, reduceMotion: true) == nil)
}

@Test func aFrameIsAFunctionOfTheClock() {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000.3)
    #expect(Motion.levels(count: 5, now: now) == Motion.levels(count: 5, now: now))
    let frames = (0..<14).map { Motion.levels(count: 5, now: now + Double($0) / 7) }
    #expect(Set(frames.map { $0.description }).count > 7)  // it moves
    #expect(frames.allSatisfy { $0.allSatisfy { (1...8).contains($0) } })
    // Within one seventh of a second the bars hold still.
    let step = (now.timeIntervalSinceReferenceDate * 7).rounded(.down) / 7
    let start = Date(timeIntervalSinceReferenceDate: step)
    #expect(Motion.levels(count: 5, now: start + 0.01) == Motion.levels(count: 5, now: start + 0.13))
}

@Test func segmentsLightAtOnceAndFadeSlowly() {
    #expect(Motion.phosphor(wasOn: false, isOn: true, age: 0.03) == 1)
    #expect(Motion.phosphor(wasOn: true, isOn: false, age: 0) == 1)
    #expect(Motion.phosphor(wasOn: true, isOn: false, age: 0.25) > 0)
    #expect(Motion.phosphor(wasOn: true, isOn: false, age: 0.5) == 0)
    #expect(Motion.phosphor(wasOn: true, isOn: true, age: 0) == 1)
}

@Test func theElapsedTimeKnowsItsLastChange() {
    let since = Date(timeIntervalSinceReferenceDate: 1000)
    let change = Motion.elapsedChange(since: since, now: since + 52.2)
    #expect(change.current == "52 s")
    #expect(change.previous == "51 s")
    #expect(abs(change.age - 0.2) < 0.0001)
    let minute = Motion.elapsedChange(since: since, now: since + 61.4)
    #expect(minute.current == "1 min")
    #expect(minute.previous == nil)  // 61 s and 60 s both read "1 min"
    let rollover = Motion.elapsedChange(since: since, now: since + 60.1)
    #expect(rollover.previous == "59 s")
}

@Test func theKnobOvershootsAndSettles() {
    #expect(Motion.knobProgress(age: 0) < 0.01)
    let peak = stride(from: 0.0, to: Motion.knobTravel, by: 0.005).map(Motion.knobProgress).max() ?? 0
    #expect(peak > 1.02)  // the small overshoot
    #expect(Motion.knobProgress(age: Motion.knobTravel) == 1)
}

@Test func lampsWarmUpWithAFlicker() {
    let samples = stride(from: 0.0, to: Motion.warmUp, by: 0.02).map { Motion.lamp(isOn: true, age: $0) }
    #expect(samples.first == 0.25)
    #expect(samples.contains(0.4))
    #expect(Motion.lamp(isOn: true, age: Motion.warmUp) == 1)
    #expect(Motion.lamp(isOn: false, age: 0.2) > 0)
    #expect(Motion.lamp(isOn: false, age: Motion.coolDown) == 0)
}

@Test func theRuleDrainsOneStepASecond() {
    #expect(Motion.drainSteps(secondsLeft: 60) == 60)
    #expect(Motion.drainSteps(secondsLeft: 43) == 43)
    #expect(Motion.drainSteps(secondsLeft: 0) == 0)
    #expect(Motion.drainSteps(secondsLeft: 90, total: 90) == 60)
    #expect(Motion.drainSteps(secondsLeft: 45, total: 90) == 30)
}

@Test func theCountdownBarEmptiesWithTheSeconds() {
    #expect(Motion.countdownFraction(secondsLeft: 60) == 1)
    #expect(Motion.countdownFraction(secondsLeft: 30) == 0.5)
    #expect(Motion.countdownFraction(secondsLeft: 0) == 0)
    #expect(Motion.countdownFraction(secondsLeft: 45, total: 90) == 0.5)
    // Out of range stays in 0...1.
    #expect(Motion.countdownFraction(secondsLeft: 75) == 1)
    #expect(Motion.countdownFraction(secondsLeft: -2) == 0)
    #expect(Motion.countdownFraction(secondsLeft: 10, total: 0) == 0)
}

@Test func timesSplitIntoDigitsAndWords() {
    #expect(SegmentTime.tokens("1 h 04") == [.digits("1"), .word("h"), .digits("04")])
    #expect(SegmentTime.tokens("52 s") == [.digits("52"), .word("s")])
    #expect(SegmentTime.tokens("--") == [.digits("--")])
    #expect(SegmentTime.sameShape(SegmentTime.tokens("51 s"), SegmentTime.tokens("52 s")))
    #expect(!SegmentTime.sameShape(SegmentTime.tokens("59 s"), SegmentTime.tokens("1 min")))
    #expect(SevenSegment.segments(for: "8").count == 7)
    #expect(SevenSegment.segments(for: "1") == [.b, .c])
}

// MARK: Every state has a home

@Test func everySwitchStateHasAMarkAndALine() {
    let lidStates: [LidAwakeState] = [.off, .needsPermission, .ready, .holding, .releasedBattery(percent: 12), .releasedBattery(percent: nil), .releasedThermal, .releasedTimeLimit]
    for lid in lidStates {
        var state = PopoverState.sampleEmpty()
        state.lidAwake = lid
        let model = PanelModel(state)
        #expect(model.lid.isOn == lid.switchIsOn)
        #expect(!model.lid.detail.text.isEmpty)
        switch lid {
        case .needsPermission:
            #expect(model.lid.detail == .permissionLink(state.lidAwakeDetail))
            #expect(model.lid.indicator == .off)
        case .holding:
            #expect(model.lid.indicator == .active)
            #expect(model.badges[1].active)
        case .off:
            #expect(model.lid.indicator == .off)
        case .ready, .releasedBattery, .releasedThermal, .releasedTimeLimit:
            #expect(model.lid.indicator == .standby)
        }
    }
    let shutdownStates: [ShutdownDisplay] = [.disarmed, .waitingForAgent, .armed(grace: 120), .countdown(secondsLeft: 43)]
    for shutdown in shutdownStates {
        var state = PopoverState.sampleEmpty()
        state.shutdown = shutdown
        let model = PanelModel(state)
        #expect(model.shutdown.isOn == shutdown.switchIsOn)
        #expect(model.shutdown.indicator == (shutdown == .disarmed ? .off : .active))
        #expect(model.badges[2].active == shutdown.switchIsOn)
        if case .countdown = shutdown {
            #expect(model.shutdown.detail == .alert(state.shutdownDetail))
        } else {
            #expect(model.shutdown.detail == .plain(state.shutdownDetail))
        }
    }
}

@Test func warningsAndPromptsHaveAPlace() {
    var state = PopoverState.sampleBusyNight()
    state.sleepDisabledStuck = true
    state.automationConsentIssue = .denied
    state.controlSocketUnavailable = true
    state.dryRun = true
    state.idleSleepPrevented = true
    var model = PanelModel(state)
    #expect(model.lid.detail == .stuck(StuckAwake.line))
    #expect(model.consentLine == AutomationConsent.deniedWarning)
    #expect(model.problemLine == PopoverState.controlSocketUnavailableLine)
    #expect(model.badges.last == .init(kind: .dryRun, text: L10n.current.dryRunBadge, active: true, caution: true))
    #expect(model.idleSleepLine != nil)

    state = .sampleEmpty()
    state.automationConsentIssue = .wouldPrompt
    state.shutdown = .armed(grace: 120)
    #expect(PanelModel(state).consentLine == AutomationConsent.requestedWarning)

    state = .sampleEmpty()
    state.pendingSleepSecondsLeft = 74
    model = PanelModel(state)
    #expect(model.shutdown.detail == .pending(state.pendingShutdownDetail!))
    #expect(model.shutdown.indicator == .standby)
    #expect(model.badges[2].active)
}

@Test func theIdleDisplaySaysWhatThePanelIsFor() {
    let empty = PopoverState.sampleEmpty()
    #expect(PanelModel(empty).standby == .init(canSleep: L10n.current.standbyCanSleep, invite: L10n.current.standbyInvite))
    #expect(PanelModel(PopoverState.sampleBusyNight()).standby == nil)

    // Whatever keeps the Mac up or takes it down drops "the Mac can sleep", never the invitation.
    let holds: [(inout PopoverState) -> Void] = [
        { $0.lidAwake = .holding },
        { $0.sleepDisabledStuck = true },
        { $0.idleSleepPrevented = true },
        { $0.shutdown = .countdown(secondsLeft: 43) },
        { $0.pendingSleepSecondsLeft = 74 },
    ]
    for hold in holds {
        var state = empty
        hold(&state)
        #expect(PanelModel(state).standby == .init(canSleep: nil, invite: L10n.current.standbyInvite))
    }
    var armed = empty
    armed.shutdown = .waitingForAgent
    armed.lidAwake = .ready
    #expect(PanelModel(armed).standby?.canSleep == L10n.current.standbyCanSleep)
}

@Test func theHeadlineSplitsOnlyForTheWaitingHold() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).subline == nil)
    #expect(!PanelModel(state).showsAgents)
    state.waiting = [.init(id: "w", name: "API client", since: Date() - 60)]
    state.waitingHoldSeconds = 420
    let model = PanelModel(state)
    #expect(model.headline == L10n.current.nobodyAtWork)
    #expect(model.subline != nil)
    #expect(model.showsAgents)
    #expect("\(model.headline) · \(model.subline!)" == state.headline)
}

@Test func everyMenuBarStateHasAGlyph() {
    var state = PopoverState.sampleEmpty()
    #expect(MenuBarGlyph(state: state, frame: nil) == .idle)
    state.waiting = [.init(id: "w", name: "API client", since: Date())]
    #expect(MenuBarGlyph(state: state, frame: nil) == .waiting)
    state.shutdown = .armed(grace: 120)
    #expect(MenuBarGlyph(state: state, frame: nil) == .armed(.pause))
    state.shutdown = .countdown(secondsLeft: 43)
    #expect(MenuBarGlyph(state: state, frame: nil) == .countdown)
    state = .sampleEmpty()
    state.pendingSleepSecondsLeft = 60
    #expect(MenuBarGlyph(state: state, frame: nil) == .countdown)
    state = .sampleEmpty()
    state.lidAwake = .holding
    #expect(MenuBarGlyph(state: state, frame: nil) == .lidHeld(.flat))

    let busy = PopoverState.sampleBusyNight()  // armed and lid held
    #expect(MenuBarGlyph(state: busy, frame: nil) == .armed(.bars(MenuBarGlyph.stillLevels)))
    var working = busy
    working.shutdown = .disarmed
    working.lidAwake = .off
    #expect(MenuBarGlyph(state: working, frame: 3) == .working(levels: MenuBarGlyph.levels(frame: 3)))
    #expect(MenuBarGlyph.levels(frame: 0) != MenuBarGlyph.levels(frame: 1))
}

@MainActor
@Test func glyphsAreEighteenPointTemplates() {
    for glyph: MenuBarGlyph in [.idle, .working(levels: [2, 4, 3]), .waiting, .lidHeld(.flat), .armed(.flat), .countdown] {
        let image = glyph.image()
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
    }
}

// MARK: Rendering

/// Bytes that differ by more than the rasterizer's noise (two levels); every byte when the sizes differ.
private func visiblyDifferentBytes(_ a: Data, _ b: Data) -> Int {
    guard a.count == b.count else { return max(a.count, b.count) }
    return zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 2 ? 1 : 0) }
}

private func pixels(of url: URL) throws -> Data {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let data = try #require(image.dataProvider?.data)
    return data as Data
}

@MainActor
@Test func everyReviewCaseRendersInBothLanguagesAndAppearances() async throws {
    registerFonts()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasttrack-review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = try await PreviewRenderer.renderReviewSet(to: folder, now: Date(timeIntervalSinceReferenceDate: 800_000_000))
    #expect(files.count == PreviewRenderer.ReviewCase.allCases.count * 4 + 6 + 2 + 1 + 2)
    for file in files {
        #expect(FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent)")
    }
    // Light and dark differ (the stage and the panel), English and French differ (the words).
    #expect(try pixels(of: folder.appending(path: "busy-en-light.png")) != pixels(of: folder.appending(path: "busy-en-dark.png")))
    #expect(try pixels(of: folder.appending(path: "busy-en-dark.png")) != pixels(of: folder.appending(path: "busy-fr-dark.png")))
}

@MainActor
@Test func theSameInstantRendersTheSameFrame() throws {
    registerFonts()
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
    #expect(try visiblyDifferentBytes(pixels(of: a), pixels(of: c)) > 0)  // the level bars moved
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

// MARK: Brand pages

/// The README banner and the social card draw the display by hand in HTML; their legends and
/// switch captions must be the words the app prints, or the pictures disagree with the screenshots.
@Test func theBrandPagesUseTheAppsWords() throws {
    let source = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Assets/src", directoryHint: .isDirectory)
    func matches(_ pattern: String, in text: String) throws -> [String] {
        let regex = try Regex(pattern)
        return text.matches(of: regex).compactMap { $0.output[1].substring.map(String.init) }
    }
    Language.withLanguage(.english) {
        let s = L10n.current
        let legends = [s.agentsSection, s.rowLidClosed, s.rowShutdown].map { $0.uppercased() }
        for page in ["banner.html", "social.html"] {
            guard let html = try? String(contentsOf: source.appending(path: page), encoding: .utf8),
                  let found = try? matches(#"<span class="lg[^"]*">([^<]+)</span>"#, in: html)
            else {
                Issue.record("\(page) unreadable")
                continue
            }
            #expect(found.map { $0.uppercased() } == legends, "\(page)")
        }
        let banner = (try? String(contentsOf: source.appending(path: "banner.html"), encoding: .utf8)) ?? ""
        let captions = (try? matches(#"<small>([^<]+)</small>"#, in: banner)) ?? []
        #expect(captions == [s.shutdownDetail(.armed(grace: 120)), s.lidAwakeDetail(.holding)])
    }
}
