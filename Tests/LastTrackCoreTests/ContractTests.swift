import LastTrackCore
import Foundation
import Testing

// The shared contracts of features F1 to F11: settings and their table, the new wire fields, the
// manual hold, notification gating, the busy backstop and the provider composer.

@Suite struct ConfigTable {
    @Test func everyKeyHasASectionADefaultAndATitle() {
        for key in ConfigKey.allCases {
            #expect(ConfigSection.allCases.contains(key.section))
            #expect((try? key.validate(key.defaultValue)) == key.defaultValue, "\(key) default is invalid")
            #expect(!key.title.isEmpty)
        }
        #expect(ConfigSection.allCases.flatMap(\.keys).count == ConfigKey.allCases.count)
        #expect(ConfigKey.notifications.defaultValue == .bool(false))
        #expect(ConfigKey.lockOnLidClose.defaultValue == .bool(true))
        #expect(ConfigKey.lidHoldCapHours.defaultValue == .number(12))
        #expect(ConfigKey.endAction.defaultValue == .text("shutdown"))
        #expect(ConfigKey.language.defaultValue == .text(ConfigKey.systemLanguage))
    }

    @Test func theRawValuesAreTheDefaultsKeys() throws {
        #expect(ConfigKey.notifications.rawValue == Settings.Key.notificationsEnabled)
        #expect(ConfigKey.lidHoldCapHours.rawValue == Settings.Key.lidHoldCapHours)
        #expect(ConfigKey.language.rawValue == Settings.Key.language)
        #expect(try ConfigKey.named("LIDHOLDCAPHOURS") == .lidHoldCapHours)
        #expect(throws: ConfigError.unknownKey("lidAwake")) { try ConfigKey.named("lidAwake") }
    }

    @Test(arguments: [
        (ConfigKey.endAction, "Sleep", ConfigValue.text("sleep")),
        (.grace, "300", .number(300)),
        (.lidHoldCapHours, "0", .number(0)),
        (.lidHoldCapHours, "72", .number(72)),
        (.batteryFloor, "5", .number(5)),
        (.keepDisplayOn, "yes", .bool(true)),
        (.notifications, "off", .bool(false)),
        (.customAgentNames, "aider, goose ,aider", .list(["aider", "goose"])),
        (.extraClaudeRoots, "~/.claude-work/,/Users/x/.claude-b", .list(["~/.claude-work", "/Users/x/.claude-b"])),
        (.extraClaudeRoots, "", .list([])),
        (.language, "fr", .text("fr")),
        (.language, "system", .text("system")),
    ])
    func parsesWhatTheCLITypes(key: ConfigKey, text: String, expected: ConfigValue) throws {
        #expect(try key.parse(text) == expected)
    }

    @Test(arguments: [
        (ConfigKey.endAction, "reboot", ConfigError.expectsChoice(key: .endAction, choices: ["shutdown", "sleep"])),
        (.grace, "3601", .expectsNumber(key: .grace, min: 0, max: 3600)),
        (.grace, "1.5", .expectsNumber(key: .grace, min: 0, max: 3600)),
        (.lidHoldCapHours, "73", .expectsNumber(key: .lidHoldCapHours, min: 0, max: 72)),
        (.batteryFloor, "-1", .expectsNumber(key: .batteryFloor, min: 5, max: 95)),
        (.batteryFloor, "0", .expectsNumber(key: .batteryFloor, min: 5, max: 95)),
        (.batteryFloor, "4", .expectsNumber(key: .batteryFloor, min: 5, max: 95)),
        (.keepDisplayOn, "maybe", .expectsOnOff(key: .keepDisplayOn)),
        (.customAgentNames, "rm -rf", .invalidEntry(key: .customAgentNames, entry: "rm -rf")),
        (.extraClaudeRoots, "relative/path", .invalidEntry(key: .extraClaudeRoots, entry: "relative/path")),
        (.extraClaudeRoots, "/a,/b,/c,/d,/e,/f,/g,/h", .tooManyEntries(key: .extraClaudeRoots, max: 7)),
    ])
    func refusesWhatTheWindowRefuses(key: ConfigKey, text: String, expected: ConfigError) {
        #expect(throws: expected) { try key.parse(text) }
    }

    @Test func applyingAnAssignmentChangesOnlyThatSetting() throws {
        let base = Settings()
        #expect(base.applying(try .parsing(key: "endAction", value: "sleep")) == Settings(endAction: .sleep))
        #expect(base.applying(try .parsing(key: "grace", value: "30")) == Settings(grace: 30))
        #expect(base.applying(try .parsing(key: "language", value: "fr")) == Settings(language: .french))
        #expect(Settings(language: .english).applying(try .parsing(key: "language", value: "system")) == Settings())
        #expect(base.applying(try .parsing(key: "customAgentNames", value: "aider")) == Settings(customAgentNames: ["aider"]))
        #expect(base.applying(.endAction(.sleep)).endAction == .sleep)
        for key in ConfigKey.allCases {
            #expect(base.applying(try ConfigAssignment(key, key.defaultValue)) == base, "\(key)")
        }
    }

    @Test func anAssignmentIsValidatedOnTheWire() throws {
        let good = try ControlWire.decodeLine(ControlRequest.self, from: Data(#"{"cmd":"setConfig","key":"grace","value":1}"#.utf8))
        #expect(good == .setConfig(try ConfigAssignment(.grace, .number(1))))
        for bad in [
            #"{"cmd":"setConfig","key":"grace","value":-5}"#, #"{"cmd":"setConfig","key":"lidAwake","value":true}"#,
            #"{"cmd":"setConfig","key":"keepDisplayOn","value":"on"}"#, #"{"cmd":"setConfig","key":"grace"}"#,
        ] {
            #expect(throws: (any Error).self, "\(bad)") { try ControlWire.decodeLine(ControlRequest.self, from: Data(bad.utf8)) }
        }
    }

    @Test func theReportListsEverySettingAndRoundTrips() throws {
        let report = ConfigReport(app: .running, settings: Settings(endAction: .sleep, customAgentNames: ["aider"]))
        #expect(Set(report.settings.keys) == Set(ConfigKey.allCases.map(\.rawValue)))
        #expect(report.value(.endAction) == .text("sleep"))
        let data = try ControlWire.encodeLine(ControlResponse.success(report))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""grace":120"#) && text.contains(#""customAgentNames":["aider"]"#))
        #expect(try ControlWire.decodeLine(ControlResponse.self, from: data).config == report)
    }

    @Test func newSettingsSurviveSaveAndLoad() throws {
        let suite = "lasttrack.contracts.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(
            endAction: .sleep, lidHoldCapHours: 0, keepDisplayOn: true, lockOnLidClose: false, countdownSound: false,
            notificationsEnabled: true, notifyWaiting: false, notificationsHideNames: true, notificationHintDismissed: true,
            customAgentNames: ["aider"], extraClaudeRoots: ["~/.claude-work"], language: .french)
        settings.save(to: defaults)
        #expect(Settings.load(from: defaults) == settings)
        Settings().save(to: defaults)
        #expect(defaults.object(forKey: Settings.Key.language) == nil)
        #expect(Settings.load(from: defaults) == Settings())
    }

    @Test func aHandEditedFileIsClamped() {
        let wild = Settings(lidHoldCapHours: 500, customAgentNames: ["ok", "not ok", "ok"], extraClaudeRoots: ["relative"])
        let clamped = wild.clamped()
        #expect(clamped.lidHoldCapHours == 72)
        #expect(clamped.customAgentNames == ["ok"])
        #expect(clamped.extraClaudeRoots.isEmpty)
    }
}

@Suite struct NewRequestShapes {
    @Test(arguments: [
        (ControlRequest.armShutdown(grace: nil, action: .sleep), #"{"action":"sleep","cmd":"armShutdown"}"#),
        (.armShutdown(grace: 60, action: .shutdown), #"{"action":"shutdown","cmd":"armShutdown","grace":60}"#),
        (.startManualHold(.untilTurnedOff), #"{"cmd":"startManualHold"}"#),
        (.startManualHold(.duration(7200)), #"{"cmd":"startManualHold","seconds":7200}"#),
        (.startManualHold(.until(Date(timeIntervalSince1970: 1_796_524_340))), #"{"cmd":"startManualHold","until":"2026-12-06T02:32:20Z"}"#),
        (.stopManualHold, #"{"cmd":"stopManualHold"}"#),
        (.config, #"{"cmd":"config"}"#),
    ])
    func encodesToOneStableLine(request: ControlRequest, json: String) throws {
        #expect(try line(request) == json + "\n")
        #expect(try ControlWire.decodeLine(ControlRequest.self, from: Data(json.utf8)) == request)
    }

    @Test func onlyConfigIsReadOnly() throws {
        #expect(!ControlRequest.config.isSwitching)
        #expect(ControlRequest.stopManualHold.isSwitching)
        #expect(ControlRequest.startManualHold(.untilTurnedOff).isSwitching)
        #expect(ControlRequest.setConfig(try ConfigAssignment(.grace, .number(5))).isSwitching)
    }

    @Test(arguments: [
        #"{"cmd":"startManualHold","seconds":30}"#, #"{"cmd":"startManualHold","seconds":90000}"#,
        #"{"cmd":"armShutdown","action":"reboot"}"#,
    ])
    func rejectsBadLines(json: String) {
        #expect(throws: (any Error).self) { try ControlWire.decodeLine(ControlRequest.self, from: Data(json.utf8)) }
    }

    @Test func anOlderStatusWithoutTheNewKeysStillDecodes() throws {
        let old = #"""
            {"app":"notRunning","dryRun":null,"generatedAt":"2026-12-06T02:32:20Z","idleSleep":null,"lidAwake":null,"power":null,"schema":1,"sessions":[],"shutdown":null,"waiting":[],"work":{"agentCount":0,"present":false,"scanFailed":false,"sessionCount":0,"uncertainCount":0,"waitingCount":0,"waitingHoldSeconds":null}}
            """#
        let report = try ControlWire.decodeLine(StatusReport.self, from: Data(old.utf8))
        #expect(report.manualHold == nil && report.display == nil)
    }
}

@Suite struct ManualHoldRules {
    @Test func spansBecomeHolds() {
        #expect(ManualHoldSpan.duration(3600).hold(startingAt: t0) == ManualHold(startedAt: t0, endsAt: t0 + 3600))
        #expect(ManualHoldSpan.untilTurnedOff.hold(startingAt: t0) == ManualHold(startedAt: t0, endsAt: nil))
        #expect(ManualHoldSpan.until(t0 - 1).hold(startingAt: t0) == nil)
        #expect(ManualHoldSpan.duration(30).hold(startingAt: t0) == nil)
    }

    @Test func aHoldEndsAtItsTime() {
        let hold = ManualHold(startedAt: t0, endsAt: t0 + 120)
        #expect(hold.isActive(at: t0 + 119))
        #expect(!hold.isActive(at: t0 + 120))
        #expect(hold.secondsLeft(at: t0 + 60) == 60)
        #expect(ManualHold(startedAt: t0, endsAt: nil).secondsLeft(at: t0 + 1_000_000) == nil)
        #expect(ManualHoldDisplay(hold, now: t0 + 200) == nil)
        #expect(ManualHoldDisplay(nil, now: t0) == nil)
    }

    @Test func aClockTimeIsTheNextOne() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // t0 is 02:32:20 UTC.
        #expect(ManualHoldSpan.nextOccurrence(hour: 3, minute: 0, after: t0, calendar: calendar) == t0 + 27 * 60 + 40)
        #expect(ManualHoldSpan.nextOccurrence(hour: 2, minute: 0, after: t0, calendar: calendar) == t0 + 24 * 3600 - 32 * 60 - 20)
    }
}

@Suite struct NotificationGating {
    @Test func theMasterSwitchAndTheToggleBothMatter() {
        let event = NotificationEvent.allAgentsFinished
        #expect(!event.isEnabled(in: Settings()))
        #expect(event.isEnabled(in: Settings(notificationsEnabled: true)))
        #expect(!event.isEnabled(in: Settings(notificationsEnabled: true, notifyAllDone: false)))
        for kind in NotificationKind.allCases {
            #expect(kind.isEnabled(in: Settings()), "\(kind) toggle defaults on")
        }
    }

    @Test func namesStayOutOfLogsAndCanBeHidden() {
        let event = NotificationEvent.sessionWaiting(sessionID: "s1", name: "Secret project")
        #expect(!event.logLine.contains("Secret"))
        #expect(!event.identifier.contains("Secret"))
        #expect(event.text(hideSessionNames: false).body.contains("Secret project"))
        #expect(!event.text(hideSessionNames: true).body.contains("Secret"))
    }

    @Test func theAppFillsTheProjectFolderNeverTheTitle() {
        var waiting = session("s1", status: .waiting, since: t0 - 40)
        waiting.name = "Fix the login bug the customer reported"
        waiting.cwd = "/w/billing-service"
        var rooted = session("s2", status: .waiting, since: t0 - 40)
        rooted.cwd = "/"
        let snapshot = Snapshot(takenAt: t0, sessions: [waiting, rooted])
        let named = NotificationEvent.sessionWaiting(sessionID: "s1", name: nil).named(from: snapshot)
        #expect(named == .sessionWaiting(sessionID: "s1", name: "billing-service"))
        #expect(!named.text(hideSessionNames: false).body.contains("login"))
        #expect(NotificationEvent.sessionWaiting(sessionID: "s2", name: nil).named(from: snapshot)
            == .sessionWaiting(sessionID: "s2", name: nil))
        #expect(NotificationEvent.allAgentsFinished.named(from: snapshot) == .allAgentsFinished)
    }
}

@Suite struct BusyBackstopRule {
    /// F3b folds into the uncertain rule: a stalled busy session keeps nothing awake and holds the
    /// end action off, like an unknown one.
    @Test func aStalledBusySessionIsUncertain() {
        var stalled = session("s1", status: .busy, since: t0 - 3600)
        stalled.stalled = true
        #expect(!stalled.isWorking && !stalled.isBusy && stalled.isUncertain)
        let snapshot = Snapshot(takenAt: t0, sessions: [stalled])
        #expect(snapshot.summary.workingCount == 0)
        #expect(snapshot.summary.uncertainCount == 1)
        #expect(WorkRule.blocksShutdown(snapshot.summary, now: t0, waitingPatience: Settings().waitingPatience))
    }
}

@Suite struct ProviderComposer {
    private struct Fixed: AgentProviding {
        var result: AgentProviderResult
        var seen: @Sendable (AgentScanContext) -> Void = { _ in }
        func scan(_ context: AgentScanContext) -> AgentProviderResult {
            seen(context)
            return result
        }
    }

    @Test func providersAreMergedInOrderWithoutDuplicates() {
        var codex = session("codex-1", status: .busy, since: t0 - 60)
        codex.kind = .codex
        codex.source = .rollout
        codex.pid = 900
        let primary = Snapshot(takenAt: t0, sessions: [session("s1", status: .busy, since: t0 - 60)])
        let claimedSeen = LockedBox<Set<Int32>>([])
        let composed = AgentScanComposer.compose(primary, providers: [
            Fixed(result: AgentProviderResult(sessions: [codex], claimedPIDs: [900, 901], claudeRoots: [])),
            Fixed(result: AgentProviderResult(sessions: [codex], uncertainCount: 1, failed: true, claudeRoots: ["/r"]),
                  seen: { context in claimedSeen.withLock { $0 = context.claimedPIDs } }),
        ], settings: ScanSettings(), now: t0)
        #expect(composed.sessions.map(\.id) == ["s1", "codex-1"])
        #expect(composed.unrecognizedSessionCount == 1)
        #expect(composed.scanFailed)
        #expect(composed.claudeRoots == ["/r"])
        #expect(composed.showsToolBadges)
        #expect(claimedSeen.withLock { $0 }.isSuperset(of: [900, 901]))
    }
}

/// A lock for the composer test's closure (Swift Testing runs tests in parallel).
private final class LockedBox<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
