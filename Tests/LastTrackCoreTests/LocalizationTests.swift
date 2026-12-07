import LastTrackCore
import Foundation
import Testing

/// Every string a language produces, labelled: its stored constants found by reflection (so a new
/// constant is covered without touching this file), then every method called with sample values.
private func everyString(_ strings: any Localization) -> [(label: String, text: String)] {
    var found: [(String, String)] = []
    func collect(_ value: Any, _ label: String) {
        if let text = value as? String {
            found.append((label, text))
            return
        }
        for (index, child) in Mirror(reflecting: value).children.enumerated() {
            collect(child.value, "\(label).\(child.label ?? String(index))")
        }
    }
    collect(strings, "")

    func add(_ label: String, _ text: String) { found.append((label, text)) }
    add("stuckDoctorNote", strings.stuckDoctorNote)
    add("permissionMissingReply", strings.permissionMissingReply)
    add("sudoersMissingNote", strings.sudoersMissingNote)
    let installProblems: [PrivilegeInstallProblem] = [
        .invalidUserName("john smith"), .invalidHomeFolder, .ruleNotActive, .promptFailed(status: 1), .unexpected,
    ]
    for problem in installProblems {
        add("privilegeInstallProblem(\(problem))", strings.privilegeInstallProblem(problem))
        add("privilegeInstallDetail(\(problem))", strings.privilegeInstallDetail(problem))
    }
    add("colon", strings.colon("x"))
    for count in [0, 1, 2, 12] {
        add("agentsAtWork(\(count))", strings.agentsAtWork(count))
        add("waitingHoldHeadline(\(count))", strings.waitingHoldHeadline(sessions: count, remaining: "7 min"))
        add("moreChildren(\(count))", strings.moreChildren(count))
        add("moreChildrenAccessibility(\(count))", strings.moreChildrenAccessibility(count))
        add("backgroundCommands(\(count))", strings.backgroundCommands(count))
        add("idleCommands(\(count))", strings.idleCommands(count))
        add("sessionCount(\(count))", strings.sessionCount(count))
        add("uncertainSessions(\(count))", strings.uncertainSessions(count))
        add("uncertainNote(\(count))", strings.uncertainNote(count))
        add("countdownSpoken(\(count))", strings.countdownSpoken(secondsLeft: count, pending: false))
        add("countdownSpoken(\(count), pending)", strings.countdownSpoken(secondsLeft: count, pending: true))
    }
    for flag in [false, true] {
        add("sectionAccessibility(\(flag))", strings.sectionAccessibility("SWITCHES", dryRun: flag))
        add("pendingSleepDetail(\(flag))", strings.pendingSleepDetail(secondsLeft: 90, resetFailed: flag))
        add("countdownTitle(\(flag))", strings.countdownTitle(pending: flag))
        add("countdownSubtitle(\(flag), dry)", strings.countdownSubtitle(pending: flag, dryRun: true))
        add("countdownSubtitle(\(flag))", strings.countdownSubtitle(pending: flag, dryRun: false))
        add("countdownCancelAccessibility(\(flag))", strings.countdownCancelAccessibility(pending: flag))
        add("statusTitle(\(flag))", strings.statusTitle(running: flag))
        add("bootReset(\(flag))", strings.bootReset(installed: flag))
    }
    add("workingFor", strings.workingFor("12 min"))
    add("idleFor", strings.idleFor("12 min"))
    add("childAccessibility", strings.childAccessibility(name: "build:ui", elapsed: "12 min"))
    add("waitingAccessibility", strings.waitingAccessibility(name: "Gym tracker", elapsed: "3 min"))
    for thermal in [ThermalLevel.nominal, .fair, .serious, .critical] {
        for (percent, unreadable) in [(Int?.some(82), false), (nil, true), (nil, false)] {
            for onBattery in [false, true] {
                add("powerSummary", strings.powerSummary(onBattery: onBattery, percent: percent, unreadable: unreadable, thermal: thermal))
            }
        }
    }
    add("powerAccessibility", strings.powerAccessibility("x"))
    for symbol in [BarSymbol.idle, .working, .shutdownArmed, .heldAwake] {
        add("barAccessibility(\(symbol))", strings.barAccessibility(symbol: symbol, count: nil))
        add("barAccessibility(\(symbol), 3)", strings.barAccessibility(symbol: symbol, count: 3))
    }
    let lidStates: [LidAwakeState] = [.off, .needsPermission, .ready, .holding, .releasedBattery(percent: 12), .releasedBattery(percent: nil), .releasedThermal, .releasedTimeLimit]
    for state in lidStates { add("lidAwakeDetail(\(state))", strings.lidAwakeDetail(state)) }
    for scope in [LidAwakeScope.agents, .always] { add("lidScope(\(scope))", strings.lidScope(scope)) }
    for problem in [SleepDisabledProblem.stuck, .releaseDidNotTake(retryIn: 30), .commandFailed(retryIn: 30)] {
        add("sleepDisabledProblem(\(problem))", strings.sleepDisabledProblem(problem))
    }
    let idleStates: [IdleAwakeState] = [.off, .ready, .holding, .releasedBattery(percent: 9), .releasedBattery(percent: nil), .releasedThermal]
    for state in idleStates { add("idleSleepDetail(\(state))", strings.idleSleepDetail(state)) }
    for display in [ShutdownDisplay.disarmed, .waitingForAgent, .armed(grace: 120), .countdown(secondsLeft: 43)] {
        add("shutdownDetail(\(display))", strings.shutdownDetail(display))
    }
    add("waitingHoldShutdownDetail", strings.waitingHoldShutdownDetail(remaining: "7 min", grace: "2 min"))
    add("shutdownHeldOff", strings.shutdownHeldOff("x"))
    add("sleepHeldOff", strings.sleepHeldOff("x"))
    add("unknownState", strings.unknownState("x"))
    add("graceIgnored", strings.graceIgnored(kept: "2 min", requested: 10))
    for status in [PrivilegeStatus.installed, .missing, .unknown] { add("privilegeStatus(\(status))", strings.privilegeStatus(status)) }
    for permission in [AppleEventPermission.granted, .denied, .wouldPrompt, .unknown] {
        add("appleEventStatus(\(permission))", strings.appleEventStatus(permission))
    }
    for status in [LoginItemStatus.enabled, .disabled, .unknown] { add("loginItemStatus(\(status))", strings.loginItemStatus(status)) }
    let problems: [UsageProblem] = [
        .noCommand, .alwaysWithIdle, .idleExpectsOnOff(got: nil), .idleExpectsOnOff(got: "x"),
        .extraArguments(command: "status", extra: "x"), .alwaysOnlyWithOn, .awakeExpectsOnOff(got: "x"), .graceOnlyWithArm,
        .shutdownExpectsAction(got: "x"), .unknownCommand("x"), .graceRange(min: 0, max: 3600), .timeoutNotPositive,
        .missingValue(option: "--grace"), .unknownOption(command: "status", option: "-x"), .missingArgument(command: "awake"),
        .actionOnlyWithArm, .actionExpects(got: "x"), .holdExpects(got: nil), .holdExpects(got: "x"), .holdDuration(got: "x"),
        .holdClock(got: "x"), .configExpects(got: nil), .configExpects(got: "x"), .config(.unknownKey("x")),
    ]
    for problem in problems { add("usageProblem(\(problem))", strings.usageProblem(problem)) }
    add("warning", strings.warning("x"))
    add("bootResetMissingNote", strings.bootResetMissingNote(path: "/x"))
    add("skippedClaudeRootNote", strings.skippedClaudeRootNote(path: "/x"))
    add("skippedCodexRootNote", strings.skippedCodexRootNote(path: "/x"))
    add("olderRuleNote", strings.olderRuleNote)
    add("ruleKept", strings.ruleKept("/x"))
    add("bootResetKept", strings.bootResetKept("/x"))
    add("adminWindowWillOpen", strings.adminWindowWillOpen(removing: "/x", and: "/y"))

    // End action, manual hold, notifications, config (the contracts of features F1 to F11).
    for action in EndAction.allCases {
        add("endActionSwitchTitle(\(action))", strings.endActionSwitchTitle(action))
        add("endActionSelectorLabel(\(action))", strings.endActionSelectorLabel(action))
        add("endActionName(\(action))", strings.endActionName(action))
        add("endActionArmedReminder(\(action))", strings.endActionArmedReminder(action))
        add("waitingHoldEndActionDetail(\(action))", strings.waitingHoldEndActionDetail(remaining: "7 min", grace: "2 min", action: action))
        for display in [ShutdownDisplay.disarmed, .waitingForAgent, .armed(grace: 120), .countdown(secondsLeft: 43)] {
            add("endActionDetail(\(display), \(action))", strings.endActionDetail(display, action: action))
        }
        for reason in EndActionCancelReason.allCases {
            let event = NotificationEvent.endActionCancelled(action: action, reason: reason)
            add("notificationTitle(\(event))", strings.notificationTitle(event))
            add("notificationBody(\(event))", strings.notificationBody(event, name: nil))
        }
    }
    for flag in [false, true] { add("sleepCountdownSubtitle(\(flag))", strings.sleepCountdownSubtitle(dryRun: flag)) }
    for remaining in [String?.some("1 h 59"), nil] {
        add("manualHoldAccessibility(\(String(describing: remaining)))", strings.manualHoldAccessibility(remaining: remaining))
        add("manualHoldDetail(\(String(describing: remaining)))", strings.manualHoldDetail(remaining: remaining))
    }
    for hours in ManualHoldSpan.presetHours { add("manualHoldForHours(\(hours))", strings.manualHoldForHours(hours)) }
    for kind in AgentKind.allCases {
        add("agentKindBadge(\(kind))", strings.agentKindBadge(kind))
        add("agentKindName(\(kind))", strings.agentKindName(kind))
        add("agentKindMark(\(kind))", strings.agentKindMark(kind))
    }
    add("profileAccessibility", strings.profileAccessibility(".claude-work"))
    let events: [NotificationEvent] = [
        .allAgentsFinished, .lidHoldReleased(.battery(percent: 12)), .lidHoldReleased(.battery(percent: nil)),
        .lidHoldReleased(.thermal), .lidHoldReleased(.timeLimit(hours: 12)),
    ]
    for event in events {
        add("notificationTitle(\(event))", strings.notificationTitle(event))
        add("notificationBody(\(event))", strings.notificationBody(event, name: nil))
    }
    let waiting = NotificationEvent.sessionWaiting(sessionID: "s1", name: "Gym tracker")
    add("notificationTitle(waiting)", strings.notificationTitle(waiting))
    add("notificationBody(waiting, named)", strings.notificationBody(waiting, name: "Gym tracker"))
    add("notificationBody(waiting)", strings.notificationBody(waiting, name: nil))
    for authorization in NotificationAuthorization.allCases {
        add("notificationAuthorizationStatus(\(authorization))", strings.notificationAuthorizationStatus(authorization))
    }
    for section in ConfigSection.allCases { add("configSectionTitle(\(section))", strings.configSectionTitle(section)) }
    for key in ConfigKey.allCases {
        add("configTitle(\(key))", strings.configTitle(key))
        if let help = strings.configHelp(key) { add("configHelp(\(key))", help) }
        add("configValueText(\(key))", strings.configValueText(key, key.defaultValue))
    }
    add("configValueText(lidHoldCapHours, 0)", strings.configValueText(.lidHoldCapHours, .number(0)))
    add("configValueText(customAgentNames)", strings.configValueText(.customAgentNames, .list(["aider", "goose"])))
    for language in [Language?.none, .english, .french] {
        add("languageChoiceName(\(String(describing: language)))", strings.languageChoiceName(language))
    }
    let configErrors: [ConfigError] = [
        .unknownKey("x"), .expectsOnOff(key: .keepDisplayOn), .expectsNumber(key: .grace, min: 0, max: 3600),
        .expectsChoice(key: .endAction, choices: ["shutdown", "sleep"]), .tooManyEntries(key: .extraClaudeRoots, max: 7),
        .invalidEntry(key: .extraClaudeRoots, entry: "x"), .invalidEntry(key: .customAgentNames, entry: "x y"),
    ]
    for error in configErrors { add("configProblem(\(error))", strings.configProblem(error)) }
    for flag in [false, true] { add("configListTitle(\(flag))", strings.configListTitle(running: flag)) }
    add("notImplementedYet", strings.notImplementedYet("hold"))
    for hours in [0, 12] { add("lidCapNote(\(hours))", strings.lidCapNote(hours: hours)) }
    for value in [Bool?.some(true), false, nil] {
        add("passwordAfterSleep(\(String(describing: value)))", strings.passwordAfterSleep(value))
    }
    for count in [1, 2] {
        for action in EndAction.allCases {
            add("uncertainDisplayLine(\(count), \(action))", strings.uncertainDisplayLine(count, action: action))
        }
    }
    for key in [ConfigKey.customAgentNames, .extraClaudeRoots] {
        add("configEntryPlaceholder(\(key))", strings.configEntryPlaceholder(key))
    }
    return found
}

@Suite struct LocalizationTables {
    @Test(arguments: Language.allCases)
    func noStringIsBlank(language: Language) {
        let strings = everyString(language.strings)
        #expect(strings.count > 250, "reflection found too few strings: \(strings.count)")
        for (label, text) in strings {
            #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language): \(label) is blank")
        }
    }

    @Test(arguments: Language.allCases)
    func apostrophesAreTypographic(language: Language) {
        for (label, text) in everyString(language.strings) {
            #expect(!text.contains("'"), "\(language): \(label) has a straight apostrophe: \(text)")
        }
    }

    @Test func frenchHasANoBreakSpaceBeforeDoublePunctuation() {
        for (label, text) in everyString(French()) {
            for mark in [":", ";", "?", "!", "%", "»"] {
                #expect(!text.contains(" " + mark), "French \(label) has a breakable space before \(mark): \(text)")
            }
            #expect(!text.contains("« "), "French \(label) has a breakable space after «: \(text)")
        }
    }

    @Test func englishHasNoSpaceBeforeColons() {
        for (label, text) in everyString(English()) {
            #expect(!text.contains(" :") && !text.contains("\u{00A0}"), "English \(label): \(text)")
        }
    }

    /// A language copied from English and left untranslated would pass every other check.
    @Test(arguments: Language.allCases.filter { $0 != .english })
    func everyConstantIsTranslated(language: Language) {
        // Words that are the same in both: product names, commands, units.
        let sameEverywhere: Set<String> = [
            "Claude Code", "Claude", "macOS", "--version", "--help", "--json", "--grace", "--timeout", "--dry-run", "0  ok",
            // Words French shares with English.
            "USAGE", "OPTIONS", "App", "switches", "Action",
            // Badges, help commands and language names that stay as typed.
            "CLAUDE", "CODEX", "Codex", "--action", "English", "Français", "NOTIFICATIONS", "AGENTS", "Notifications",
            "hold on|off", "hold until <HH:MM>", "config list [--json]",
            // Durations, written the same way in both.
            "2 min", "10 min", "12 h",
            // The clock-time chooser's minute field.
            "Minutes",
        ]
        let english = Dictionary(everyString(English()).map { ($0.label, $0.text) }, uniquingKeysWith: { first, _ in first })
        var untranslated: [String] = []
        for (label, text) in everyString(language.strings) where english[label] == text {
            if !sameEverywhere.contains(text), !text.hasPrefix("status ["), !text.hasPrefix("agents ["),
               !text.hasPrefix("awake "), !text.hasPrefix("shutdown "), !text.hasPrefix("wait ["), !text.hasPrefix("doctor ["),
               !label.hasPrefix("sessionCount("), !label.contains("helpCommands") || !label.hasSuffix(".usage") {
                untranslated.append("\(label) = \(text)")
            }
        }
        #expect(untranslated.isEmpty, "\(language) leaves these in English: \(untranslated)")
    }

    @Test func pluralsFollowEachLanguagesRule() {
        #expect(English().sessionCount(0) == "0 sessions")
        #expect(English().sessionCount(1) == "1 session")
        #expect(French().sessionCount(0) == "0 session")
        #expect(French().sessionCount(2) == "2 sessions")
        #expect(English().countdownSpoken(secondsLeft: 1, pending: false) == "Shutting down in 1 second")
        #expect(French().countdownSpoken(secondsLeft: 0, pending: false) == "Extinction dans 0 seconde")
    }

    @Test func elapsedTimeIsWrittenTheSameWayInEveryLanguage() {
        for language in Language.allCases {
            Language.withLanguage(language) {
                #expect(ElapsedFormatter.duration(seconds: 45) == "45 s")
                #expect(ElapsedFormatter.duration(seconds: 720) == "12 min")
                #expect(ElapsedFormatter.duration(seconds: 3840) == "1 h 04")
            }
        }
    }

    @Test func theProtocolKeepsTheEnglishReferenceTone() {
        let english = English()
        #expect(english.shutdownSwitchTitle == "Shut down when everyone is done")
        #expect(english.lidAwakeSwitchTitle == "Stay awake with the lid closed")
        #expect(english.waitingForYou == "waiting for you")
        #expect(French().shutdownSwitchTitle == "Éteindre le Mac quand tout est fini")
    }
}

@Suite struct LanguageResolution {
    @Test(arguments: [
        ("en", Language.english), ("fr", .french), ("FR", .french), ("fr-CA", .french), ("fr_FR", .french),
        ("en-GB", .english), (" fr ", .french), ("fr_FR.UTF-8", .french),
    ])
    func identifiersNameALanguage(identifier: String, expected: Language) {
        #expect(Language(identifier: identifier) == expected)
    }

    @Test(arguments: ["", "system", "de", "es-ES", "french", "zz"])
    func otherIdentifiersNameNone(identifier: String) {
        #expect(Language(identifier: identifier) == nil)
    }

    @Test func theEnvironmentWinsThenThePreferenceThenThePreferredList() {
        let env = [Language.environmentKey: "fr"]
        #expect(Language.resolve(environment: env, preference: "en", preferredLanguages: ["en-US"]) == .french)
        #expect(Language.resolve(environment: [Language.environmentKey: "en"], preference: "fr", preferredLanguages: ["fr-FR"]) == .english)
        #expect(Language.resolve(environment: [:], preference: "fr", preferredLanguages: ["en-US"]) == .french)
        #expect(Language.resolve(environment: [:], preference: nil, preferredLanguages: ["fr-FR", "en-US"]) == .french)
        #expect(Language.resolve(environment: [:], preference: nil, preferredLanguages: ["en-US", "fr-FR"]) == .english)
    }

    @Test func anUnsupportedFirstChoiceFallsThroughToTheNextSupportedOne() {
        // German first, French second: French, as macOS would pick for a French-and-English app.
        #expect(Language.resolve(environment: [:], preference: nil, preferredLanguages: ["de-DE", "fr-FR", "en"]) == .french)
        #expect(Language.resolve(environment: [Language.environmentKey: "system"], preference: "", preferredLanguages: ["fr"]) == .french)
        #expect(Language.resolve(environment: [Language.environmentKey: "de"], preference: "zz", preferredLanguages: []) == .english)
    }

    @Test func nothingSetMeansEnglish() {
        #expect(Language.resolve(environment: [:], preference: nil, preferredLanguages: []) == .english)
        #expect(Language.resolve(environment: [:], preference: nil, preferredLanguages: ["ja-JP"]) == .english)
    }

    @Test func theEnvironmentOverridesTheProcessResolution() {
        #expect(Language.resolveForProcess(environment: [Language.environmentKey: "fr"]) == .french)
        #expect(Language.resolveForProcess(environment: [Language.environmentKey: "en"]) == .english)
    }

    @Test func aScopedLanguageAppliesOnlyInsideItsScope() async {
        #expect(Language.current == .english)
        Language.withLanguage(.french) { #expect(Language.current == .french) }
        await Language.withLanguage(.french) {
            await Task.yield()
            #expect(L10n.current.nobodyAtWork == "Personne au travail")
        }
        #expect(Language.current == .english)
    }
}

@Suite struct LanguageOnTheWire {
    @Test func aRequestCarriesItsLanguageAndKeepsItsOwnKeys() throws {
        let line = try ControlWire.encodeLine(.armShutdown(grace: 300), language: .french)
        #expect(String(decoding: line, as: UTF8.self).contains(#""language":"fr""#))
        #expect(line.last == 0x0A)
        #expect(ControlWire.language(of: line) == .french)
        #expect(try ControlWire.decodeLine(ControlRequest.self, from: line) == .armShutdown(grace: 300))
    }

    @Test func noLanguageMeansEnglishAndTheLineIsUnchanged() throws {
        let plain = try ControlWire.encodeLine(ControlRequest.status)
        #expect(try ControlWire.encodeLine(.status, language: nil) == plain)
        #expect(ControlWire.language(of: plain) == .english)
        #expect(ControlWire.language(of: Data(#"{"command":"status","language":"de"}"#.utf8)) == .english)
        #expect(ControlWire.language(of: Data("not json".utf8)) == .english)
    }

    @Test func machineFieldsAreTheSameInEveryLanguage() throws {
        func object(_ language: Language) throws -> [String: Any] {
            let report = Language.withLanguage(language) {
                StatusReport(
                    app: .running, snapshot: .sampleBusyNight(now: t0), now: t0, settings: Settings(lidAwake: true),
                    policy: PolicyState(lidAwake: .holding, shutdown: .countdown(grace: 120, endsAt: t0 + 30)),
                    power: .unknown, dryRun: false)
            }
            let data = try ControlWire.encodeLine(report)
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        /// The object with its sentences (`detail`, `problem`, `warning`) taken out.
        func machinePart(_ value: Any) -> Any {
            if let dictionary = value as? [String: Any] {
                return dictionary.filter { !["detail", "problem", "warning"].contains($0.key) }.mapValues(machinePart)
            }
            if let array = value as? [Any] { return array.map(machinePart) }
            return value
        }
        let english = try object(.english)
        for language in Language.allCases {
            let other = try object(language)
            #expect(Set(other.keys) == Set(english.keys))
            #expect(NSDictionary(dictionary: machinePart(other) as! [String: Any]).isEqual(to: machinePart(english) as! [String: Any]))
        }
        #expect((english["shutdown"] as? [String: Any])?["state"] as? String == "countdown")
    }
}

@Test func theTimeLimitNotificationReadsAsASentence() {
    let event = NotificationEvent.lidHoldReleased(.timeLimit(hours: 12))
    #expect(Language.english.strings.notificationBody(event, name: nil)
        == "The 12 h time limit was reached: the Mac may sleep with the lid closed.")
    let french = Language.french.strings.notificationBody(event, name: nil)
    #expect(french.hasPrefix("Durée maximale de 12\u{00A0}h atteinte") || french.hasPrefix("Durée maximale de 12 h atteinte"))
    #expect(french.hasSuffix("le Mac peut se mettre en veille capot fermé."))
}

@Test func theWindowHelpNamesNoUnitAndTheCommandLineErrorSaysSeconds() {
    for language in Language.allCases {
        let strings = language.strings
        for key in [ConfigKey.grace, .waitingPatience] {
            let help = strings.configHelp(key) ?? ""
            #expect(!help.contains("second") && !help.contains("seconde"), "\(language) \(key): the window shows minutes")
        }
    }
    #expect(Language.english.strings.configProblem(.expectsNumber(key: .grace, min: 0, max: 3600)).contains("seconds"))
    #expect(Language.french.strings.configProblem(.expectsNumber(key: .grace, min: 0, max: 3600)).contains("secondes"))
    #expect(!Language.english.strings.configProblem(.expectsNumber(key: .batteryFloor, min: 5, max: 50)).contains("seconds"))
}

@Test(arguments: Language.allCases)
func aMissingConsentSaysTheMacSleepsInsteadAndNothingIsForced(_ language: Language) {
    let strings = language.strings
    let willSleep = language == .french ? "veille au lieu de s’éteindre" : "sleep instead of shutting down"
    let sleeps = language == .french ? "veille au lieu de s’éteindre" : "sleeps instead of shutting down"
    for text in [strings.consentRequested, strings.consentDenied, strings.consentDeniedNote] {
        #expect(text.contains(willSleep), "\(text)")
    }
    for text in [strings.consentNotYetAskedNote, strings.appleEventStatus(.denied)] {
        #expect(text.contains(sleeps), "\(text)")
    }
    for (label, text) in everyString(strings) {
        #expect(!text.lowercased().contains("forced") && !text.lowercased().contains("forcée"), "\(label): \(text)")
    }
    for text in [strings.installPrompt, strings.removePrompt, strings.sudoersMissingNote] {
        #expect(!text.contains("shutdown") && !text.contains("extinction"), "the rule no longer grants a shutdown: \(text)")
    }
}

@Test(arguments: Language.allCases)
func aRefusedUserNameNamesTheLimitInTheDetail(_ language: Language) {
    let line = language.strings.privilegeInstallDetail(.invalidUserName("john smith"))
    #expect(line.contains("john smith"))
    #expect(line.contains("255"))
    #expect(line.contains("“.”") || line.contains("«\u{00A0}.\u{00A0}»"))
}

@Test(arguments: Language.allCases)
func aRefusedUserNameIsShortInThePanelLine(_ language: Language) {
    let line = language.strings.privilegeInstallProblem(.invalidUserName("john smith"))
    #expect(line.contains("john smith"))
    #expect(line.count <= 115, "\(line.count) characters: \(line)")
    #expect(!line.contains("255"))
}

@Test func onlyTheEndActionEventIsWordedForTheSleep() {
    let held = NotificationEvent.endActionCancelled(action: .shutdown, reason: .scanFailed)
    #expect(held.worded(willSleep: true) == .endActionCancelled(action: .sleep, reason: .scanFailed))
    #expect(held.worded(willSleep: false) == held)
    let blocked = NotificationEvent.endActionCancelled(action: .sleep, reason: .sleepBlocked)
    #expect(blocked.worded(willSleep: false) == blocked)
    for event in [NotificationEvent.allAgentsFinished, .sessionWaiting(sessionID: "a", name: nil), .lidHoldReleased(.thermal)] {
        #expect(event.worded(willSleep: true) == event)
    }
}
