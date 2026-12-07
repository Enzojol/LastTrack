import Foundation
import LastTrackCore
import SwiftUI
import Testing

@testable import LastTrackUI

// What the menu-bar panel shows for each state, decided by `PanelModel` and `RowMarks`, and the
// menu-bar glyph for each state.

// MARK: States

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

@Test func aFailedInstallOfThePermissionGetsItsOwnLine() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).privilegeLine == nil)

    state.privilegeInstallProblem = .invalidUserName("john smith")
    let line = PanelModel(state).privilegeLine
    #expect(line == PrivilegeInstallProblem.invalidUserName("john smith").line)
    #expect(line?.contains("“john smith”") == true)
    #expect(line?.contains("255") == false, "the rule is for the doctor")
    #expect((line?.count ?? .max) <= 115, "two lines of the panel at most")

    state.privilegeInstallProblem = .promptFailed(status: 1)
    #expect(PanelModel(state).privilegeLine == L10n.current.privilegeInstallProblem(.promptFailed(status: 1)))
    #expect(PanelModel(state).consentLine == nil, "a line of its own, not the consent warning")
}

@Test func theShortInstallLineCarriesTheFullRuleAsItsHelp() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).privilegeDetail == nil)

    state.privilegeInstallProblem = .invalidUserName("ADMIN")
    let detail = PanelModel(state).privilegeDetail
    #expect(detail == PrivilegeInstallProblem.invalidUserName("ADMIN").detail)
    #expect(detail?.contains("255") == true, "the rule the short line leaves out")

    state.privilegeInstallProblem = .promptFailed(status: 1)
    #expect(PanelModel(state).privilegeDetail == nil, "the line already says it all")
}

@Test func theRuleOfAnEarlierVersionGetsItsOwnLineButNotInADryRun() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).olderRuleLine == nil)
    state.olderRuleGrantsShutdown = true
    #expect(PanelModel(state).olderRuleLine == PanelModel.keepingProductName(L10n.current.olderRuleLine))
    #expect(PanelModel(state).privilegeLine == nil)

    let dryRun = PopoverState(
        snapshot: .empty(at: Date()), policy: .initial, settings: Settings(), power: .unknown, now: Date(),
        launchAtLogin: false, dryRun: true, olderRuleGrantsShutdown: true)
    #expect(dryRun.olderRuleLine == nil)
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
    #expect(model.problemLine == PanelModel.keepingProductName(PopoverState.controlSocketUnavailableLine))
    #expect(model.badges.last == .init(kind: .dryRun, text: L10n.current.rowDryRun, active: true, caution: true))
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

@Test func aRefusedLoginItemHasALineAndNothingElseDoes() {
    var state = PopoverState.sampleEmpty()
    #expect(PanelModel(state).loginItemLine == nil)
    state.loginItemRefused = true
    #expect(PanelModel(state).loginItemLine == PanelModel.keepingProductName(L10n.current.loginItemRefusedLine))
    for language in Language.allCases {
        Language.withLanguage(language) {
            #expect(PanelModel(state).loginItemLine?.contains("Applications") == true)
        }
    }
}

@Test func theEmptyPanelSaysWhatItIsFor() {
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


// MARK: End action

@Test func theSwitchTitleAndTheThirdBadgeFollowTheEndAction() {
    var state = PopoverState.sampleBusyNight()
    #expect(PanelModel(state).shutdown.title == L10n.current.endActionSwitchTitle(.shutdown))
    #expect(PanelModel(state).badges[2].text == L10n.current.rowShutdown)
    #expect(PanelModel(state).badges[2].kind == .shutdown)
    state.endAction = .sleep
    let model = PanelModel(state)
    #expect(model.shutdown.title == L10n.current.endActionSwitchTitle(.sleep))
    #expect(model.badges[2].text == L10n.current.rowEndActionSleep)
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
    #expect(badge?.text == L10n.current.manualHoldBadge)
    #expect(badge?.active == true)
    #expect(badge?.detail == "1 h 59")
    // Before the dry-run badge, which stays last.
    #expect(model.badges.last?.text == L10n.current.rowDryRun)
    #expect(model.manualHoldAccessibility == L10n.current.manualHoldAccessibility(remaining: "1 h 59"))
    // With nobody listed, the footer blames the hold, not agents, and the Mac cannot sleep.
    #expect(model.idleSleepLine == L10n.current.manualHoldPreventsSleepLine)
    #expect(model.standby?.canSleep == nil)

    state.manualHold = ManualHoldDisplay(endsAt: nil, secondsLeft: nil)
    #expect(PanelModel(state).badges.first { $0.kind == .manualHold }?.detail == nil)
}

// MARK: Limits and notifications

@Test func theLimitLinesAndTheNotificationOfferHaveAPlace() {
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
    #expect(marks.badge == L10n.current.agentKindMark(.codex))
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
    let badge = L10n.current.agentKindMark(.claudeCode)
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


// MARK: Badges

@Test func onlyTheActiveBadgesShowAndNeverTheAgentsOne() {
    // Nobody at work and nothing on: no badge at all.
    #expect(PanelModel(.sampleEmpty()).shownBadges.isEmpty)

    // The busy night has agents, the lid held and the shutdown armed: the headline says the agents.
    let busy = PanelModel(.sampleBusyNight())
    #expect(busy.badges.contains { $0.kind == .agents && $0.active })
    #expect(busy.shownBadges.map(\.kind) == [.lidHold, .shutdown])
    #expect(busy.shownBadges.allSatisfy { $0.active })

    var lidOnly = PopoverState.sampleEmpty()
    lidOnly.lidAwake = .holding
    #expect(PanelModel(lidOnly).shownBadges.map(\.kind) == [.lidHold])

    // The lid switch on but holding nothing yet is not a badge.
    var ready = PopoverState.sampleEmpty()
    ready.lidAwake = .ready
    #expect(PanelModel(ready).shownBadges.isEmpty)
}

@Test func theEndActionBadgeNamesTheActionAndTheDryRunBadgeComesLast() {
    var state = PopoverState.sampleEmpty()
    state.shutdown = .armed(grace: 120)
    #expect(PanelModel(state).shownBadges.map(\.kind) == [.shutdown])
    state.endAction = .sleep
    #expect(PanelModel(state).shownBadges.map(\.kind) == [.sleep])

    // A pending follow-up counts as the end action being on.
    state = .sampleEmpty()
    state.pendingSleepSecondsLeft = 74
    #expect(PanelModel(state).shownBadges.map(\.kind) == [.shutdown])

    state = .sampleBusyNight()
    state.manualHold = ManualHoldDisplay(endsAt: Date() + 600, secondsLeft: 600)
    state.dryRun = true
    #expect(PanelModel(state).shownBadges.map(\.kind) == [.lidHold, .shutdown, .manualHold, .dryRun])
}

@Test func everyBadgeHasItsSymbolAndCautionOnlyForTheEndActionAndTheDryRun() {
    let symbols: [PanelModel.Badge.Kind: String] = [
        .lidHold: "laptopcomputer", .shutdown: "power", .sleep: "moon.fill", .manualHold: "cup.and.saucer.fill",
        .dryRun: "testtube.2",
    ]
    for (kind, symbol) in symbols { #expect(kind.symbol == symbol, "\(kind)") }

    var state = PopoverState.sampleBusyNight()
    state.manualHold = ManualHoldDisplay(endsAt: Date() + 600, secondsLeft: 600)
    state.dryRun = true
    let cautions = Dictionary(uniqueKeysWithValues: PanelModel(state).shownBadges.map { ($0.kind, $0.caution) })
    #expect(cautions == [.lidHold: false, .shutdown: true, .manualHold: false, .dryRun: true])
}

@Test(arguments: Language.allCases)
func theProductNameNeverBreaksAcrossLinesInAPanelSentence(language: Language) throws {
    try Language.withLanguage(language) {
        var state = PopoverState.sampleEmpty()
        state.controlSocketUnavailable = true
        let line = try #require(PanelModel(state).problemLine)
        #expect(line.contains("Last\u{00A0}Track"))
        #expect(!line.contains("Last Track"))
    }
}

@Test(arguments: Language.allCases)
func thePanelWritesToolMarksAsTheNamesAreWrittenWhileTheCommandLineKeepsCapitals(language: Language) throws {
    try Language.withLanguage(language) {
        let s = L10n.current
        let marks = AgentKind.allCases.map { s.agentKindMark($0) }
        #expect(marks == ["Claude", "Codex", language == .french ? "Autre" : "Other"])
        for kind in AgentKind.allCases {
            #expect(s.agentKindBadge(kind) == s.agentKindBadge(kind).uppercased(), "the command-line output is unchanged")
        }
    }
}

@Test(arguments: Language.allCases)
func theBadgeWordsAreSentenceCaseAndTheManualHoldKeepsItsTime(language: Language) throws {
    try Language.withLanguage(language) {
        let s = L10n.current
        var state = PopoverState.sampleEmpty()
        state.endAction = .sleep
        state.shutdown = .armed(grace: 120)
        state.dryRun = true
        state.manualHold = ManualHoldDisplay(endsAt: Date() + 7140, secondsLeft: 7140)
        let words = PanelModel(state).shownBadges.map(\.text)
        #expect(words == [s.rowEndActionSleep, s.manualHoldBadge, s.rowDryRun])
        let hold = try #require(PanelModel(state).shownBadges.first { $0.kind == .manualHold })
        #expect(hold.detail == "1 h 59")
    }
}

