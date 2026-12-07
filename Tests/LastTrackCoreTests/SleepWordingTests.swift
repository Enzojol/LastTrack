import LastTrackCore
import Foundation
import Testing

// While the end action is "shut down" and the Automation permission is not granted, the Mac is put
// to sleep instead, and every text says so. One fact, `EndAction.willSleep`, decides.

private let armed = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: t0 - 30))
private let counting = PolicyState(shutdown: .countdown(grace: 120, endsAt: t0 + 43))

private func popover(
    _ action: EndAction, _ permission: AppleEventPermission, policy: PolicyState = armed, dryRun: Bool = false
) -> PopoverState {
    var settings = Settings.defaults
    settings.endAction = action
    return PopoverState(
        snapshot: Snapshot(takenAt: t0, sessions: []), policy: policy, settings: settings, power: .unknown, now: t0,
        launchAtLogin: false, dryRun: dryRun, automationPermission: permission)
}

@Test(arguments: [
    (EndAction.shutdown, AppleEventPermission.granted, false),
    (.shutdown, .wouldPrompt, true),
    (.shutdown, .denied, true),
    (.shutdown, .unknown, true),
    (.sleep, .granted, true),
    (.sleep, .denied, true),
    (.sleep, .unknown, true),
])
func theEndActionWillSleepOnlyWhenItIsSleepOrTheConsentIsNotGranted(
    _ action: EndAction, _ permission: AppleEventPermission, _ sleeps: Bool
) {
    #expect(action.willSleep(automation: permission, dryRun: false) == sleeps)
    #expect(popover(action, permission).endActionWillSleep == sleeps)
    #expect(popover(action, permission).wordedEndAction == (sleeps ? .sleep : .shutdown))
}

@Test func aDryRunKeepsTheChosenActionBecauseItProbesNoConsent() {
    #expect(!EndAction.shutdown.willSleep(automation: .unknown, dryRun: true))
    #expect(!popover(.shutdown, .unknown, dryRun: true).endActionWillSleep)
    #expect(EndAction.sleep.willSleep(automation: .granted, dryRun: true))
}

@Test func theShutdownDetailAndTheCountdownSaySleepWithoutTheConsent() {
    let granted = popover(.shutdown, .granted)
    #expect(granted.shutdownDetail == "armed, shuts down 2 min after the last agent")
    #expect(granted.countdownKind == .endAction(.shutdown))
    #expect(granted.countdownKind.saysSleep == false)

    for permission in [AppleEventPermission.wouldPrompt, .denied, .unknown] {
        let state = popover(.shutdown, permission)
        #expect(state.shutdownDetail == "armed, sleeps 2 min after the last agent", "\(permission)")
        #expect(state.countdownKind == .endAction(.sleep))
        #expect(state.countdownKind.saysSleep)
        #expect(french { state.shutdownDetail } == "armé, veille 2 min après le dernier agent", "\(permission)")
        let counting = popover(.shutdown, permission, policy: counting)
        #expect(counting.shutdownDetail == "going to sleep in 43 s")
        #expect(counting.countdownKind.subtitle(dryRun: false) == L10n.current.sleepCountdownSubtitle(dryRun: false))
        #expect(L10n.current.countdownTitle(pending: counting.countdownKind.saysSleep) == "Going to sleep")
        #expect(L10n.current.countdownSpoken(secondsLeft: 43, pending: counting.countdownKind.saysSleep) == "Sleeping in 43 seconds")
        french {
            #expect(L10n.current.countdownTitle(pending: counting.countdownKind.saysSleep) == "Mise en veille du Mac")
            #expect(L10n.current.countdownSpoken(secondsLeft: 43, pending: counting.countdownKind.saysSleep) == "Veille dans 43 secondes")
        }
    }
}

@Test func theGrantedCountdownStillSaysShutDown() {
    let state = popover(.shutdown, .granted, policy: counting)
    #expect(state.countdownKind == .endAction(.shutdown))
    #expect(L10n.current.countdownTitle(pending: state.countdownKind.saysSleep) == "Shutting down")
    #expect(L10n.current.countdownSpoken(secondsLeft: 1, pending: state.countdownKind.saysSleep) == "Shutting down in 1 second")
    french {
        #expect(L10n.current.countdownTitle(pending: state.countdownKind.saysSleep) == "Extinction du Mac")
        #expect(L10n.current.countdownSpoken(secondsLeft: 1, pending: state.countdownKind.saysSleep) == "Extinction dans 1 seconde")
    }
}

@Test func theUncertainLineAndTheWaitingHoldAreWordedForSleepToo() {
    var state = popover(.shutdown, .denied)
    state.uncertainCount = 1
    #expect(state.uncertainLine == L10n.current.uncertainDisplayLine(1, action: .sleep))
    #expect(state.uncertainLine != popover(.shutdown, .granted).uncertainLine)
}

@Test func everyNotGrantedConsentShowsAWarningLineWhileArmedAndNoneOtherwise() {
    #expect(popover(.shutdown, .wouldPrompt).automationConsentLine == AutomationConsent.requestedWarning)
    #expect(popover(.shutdown, .denied).automationConsentLine == AutomationConsent.deniedWarning)
    // An unreadable consent is not granted either: it gets its own line, which says the Mac sleeps.
    let unknown = popover(.shutdown, .unknown)
    #expect(unknown.automationConsentIssue == .unknown)
    #expect(unknown.automationConsentLine == AutomationConsent.notGrantedWarning)
    #expect(unknown.automationConsentLine?.contains("sleep instead of shutting down") == true)
    #expect(french { unknown.automationConsentLine }?.contains("veille au lieu de s’éteindre") == true)
    #expect(popover(.shutdown, .granted).automationConsentLine == nil)
    // Disarmed, in a dry run, or with the end action sleep: nothing to warn about.
    #expect(popover(.shutdown, .unknown, policy: .initial).automationConsentLine == nil)
    #expect(popover(.shutdown, .unknown, dryRun: true).automationConsentLine == nil)
    #expect(popover(.sleep, .unknown).automationConsentLine == nil)
}

// MARK: The status report

private func report(
    _ action: EndAction, _ permission: AppleEventPermission, policy: PolicyState = armed, dryRun: Bool = false
) -> StatusReport {
    var settings = Settings.defaults
    settings.endAction = action
    return StatusReport(
        app: .running, snapshot: Snapshot(takenAt: t0, sessions: []), now: t0, settings: settings, policy: policy,
        power: .unknown, dryRun: dryRun, automationPermission: permission)
}

@Test func theStatusReportCarriesTheFactAndWordsItsDetailForIt() throws {
    let granted = try #require(report(.shutdown, .granted).shutdown)
    #expect(!granted.willSleep)
    #expect(granted.detail == "armed, shuts down 2 min after the last agent")
    #expect(granted.wordedAction == .shutdown)

    for permission in [AppleEventPermission.wouldPrompt, .denied, .unknown] {
        let shutdown = try #require(report(.shutdown, permission).shutdown)
        #expect(shutdown.endAction == .shutdown, "the chosen action is reported as it is")
        #expect(shutdown.willSleep)
        #expect(shutdown.detail == "armed, sleeps 2 min after the last agent")
        #expect(shutdown.wordedAction == .sleep)
    }
    let sleep = try #require(report(.sleep, .granted).shutdown)
    #expect(sleep.willSleep)
    #expect(try #require(report(.shutdown, .unknown, dryRun: true).shutdown).willSleep == false)
}

@Test func theWillSleepKeyIsInTheJSONAndAnOlderReportStillDecodes() throws {
    let shutdown = try #require(report(.shutdown, .denied).shutdown)
    let data = try ControlWire.makeEncoder().encode(shutdown)
    #expect(String(decoding: data, as: UTF8.self).contains("\"willSleep\":true"))
    #expect(try ControlWire.makeDecoder().decode(StatusReport.Shutdown.self, from: data) == shutdown)

    // A reply from a build without the key: the chosen action decides.
    let old = Data(#"{"state":"armed","endAction":"sleep","detail":"x","graceSeconds":120,"secondsLeft":null,"pendingFallback":null}"#.utf8)
    #expect(try ControlWire.makeDecoder().decode(StatusReport.Shutdown.self, from: old).willSleep)
    let oldShutdown = Data(#"{"state":"armed","detail":"x","graceSeconds":120,"secondsLeft":null,"pendingFallback":null}"#.utf8)
    #expect(try !ControlWire.makeDecoder().decode(StatusReport.Shutdown.self, from: oldShutdown).willSleep)
}
