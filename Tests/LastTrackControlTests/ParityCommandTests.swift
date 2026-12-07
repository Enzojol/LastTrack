@testable import LastTrackControl
import LastTrackCore
import Foundation
import Testing

// The commands of the end action (F1), the manual hold (F2), the settings (F11) and the doctor and
// status additions, driven through a real server on a temporary socket with a fake app behind it.

private func armedReport(action: EndAction, grace: TimeInterval = 120) -> StatusReport {
    var settings = Settings.defaults
    settings.endAction = action
    return StatusReport(
        app: .running, snapshot: .sampleBusyNight(now: referenceDate), now: referenceDate, settings: settings,
        policy: PolicyState(shutdown: .armed(grace: grace, workSeen: true, idleSince: nil)), power: .unknown, dryRun: false)
}

private func holdReport(endsIn seconds: TimeInterval?, dryRun: Bool = false) -> StatusReport {
    let hold = ManualHold(startedAt: referenceDate, endsAt: seconds.map { referenceDate + $0 })
    return StatusReport(
        app: .running, snapshot: .empty(at: referenceDate), now: referenceDate,
        policy: PolicyState(manualHold: hold), power: .unknown, dryRun: dryRun)
}

private func json(_ capture: Capture) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
}

private func run(_ arguments: [String], _ env: CLIEnvironment) async -> Int32 {
    await offThePool { CLI.run(arguments: arguments, environment: env) }
}

/// One parent, run one test at a time: each test starts a server and blocks client threads on
/// it, and several dozen of them at once starve the thread pool the sockets run on (the older
/// suites would then time out too).
@Suite(.serialized) enum ParityCommandTests {
    // MARK: End action

    @Suite struct EndActionCommands {
        @Test func armSendsTheActionAndTheConfirmationNamesIt() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(armedReport(action: .sleep)) }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["shutdown", "arm", "--action", "sleep"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.armShutdown(grace: nil, action: .sleep)])
            #expect(capture.out.contains("Sleep when everyone is done: armed, sleeps 2 min after the last agent"))
            #expect(capture.out.contains("The Mac will sleep after the last agent"))
            #expect(!capture.out.contains("shut down"))
        }

        @Test func armWithoutAnActionKeepsTheShutdownWording() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(armedReport(action: .shutdown)) }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["shutdown", "arm", "--grace", "120"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.armShutdown(grace: 120)])
            #expect(capture.out.contains("Shut down when everyone is done: armed, shuts down 2 min after the last agent"))
            #expect(capture.out.contains("The Mac will shut down after the last agent"))
        }

        @Test func armInFrenchNamesTheAction() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .success(armedReport(action: .sleep)) }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["shutdown", "arm", "--action", "sleep"], makeEnvironment(socket: socket.path, capture: capture, language: .french))

            #expect(capture.out.contains(Language.french.strings.endActionSwitchTitle(.sleep)))
            #expect(capture.out.contains(Language.french.strings.endActionArmedReminder(.sleep)))
            #expect(!capture.out.contains("Sleep when"))
        }

        @Test func theJSONReportsTheEndActionInEveryLanguage() async throws {
            var lines: [String] = []
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { _ in .success(armedReport(action: .sleep)) }
                let capture = Capture()
                let code = await run(
                    ["shutdown", "arm", "--action", "sleep", "--json"], makeEnvironment(socket: socket.path, capture: capture, language: language))
                server.stop()
                #expect(code == 0)
                lines.append(capture.out)
                let object = try json(capture)
                #expect((object["shutdown"] as? [String: Any])?["endAction"] as? String == "sleep")
                #expect(object["graceIgnored"] as? Bool == false)
            }
            #expect(Set(lines).count == 1)
        }

        @Test func aDryRunWrapsTheActionRequest() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(armedReport(action: .sleep)) }
            defer { server.stop() }
            var env = makeEnvironment(socket: socket.path, capture: Capture())
            env.dryRun = true

            let code = await run(["--dry-run", "shutdown", "arm", "--action", "sleep"], env)

            #expect(code == 0)
            #expect(log.requests == [ControlRequest.armShutdown(grace: nil, action: .sleep).requiringDryRun()])
        }

        @Test func aRefusedActionExitsThreeAndAnAppWithoutItExitsOne() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .failure(.refused, "The end action cannot change during the countdown.") }
            let capture = Capture()
            let refused = await run(["shutdown", "arm", "--action", "sleep"], makeEnvironment(socket: socket.path, capture: capture))
            server.stop()
            #expect(refused == CLIExitCode.refused.rawValue)
            #expect(capture.err.contains("cannot change during the countdown"))
            #expect(capture.out.isEmpty)

            let other = TempSocket()
            let old = try startServer(on: other) { _ in .failure(.notImplemented, "not implemented yet: shutdown arm --action sleep.") }
            defer { old.stop() }
            let notYet = Capture()
            let code = await run(["shutdown", "arm", "--action", "sleep"], makeEnvironment(socket: other.path, capture: notYet))
            #expect(code == CLIExitCode.appUnreachable.rawValue)
            #expect(notYet.err.contains("not implemented yet"))
        }

        @Test func aBadActionIsAUsageMistakeSentNowhere() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log)
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["shutdown", "arm", "--action", "reboot"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == CLIExitCode.usage.rawValue)
            #expect(log.requests.isEmpty)
            #expect(capture.out.isEmpty)
        }
    }

    // MARK: Manual hold

    @Suite struct ManualHoldCommands {
        @Test(arguments: [
            (["hold", "on"], ManualHoldSpan.untilTurnedOff),
            (["hold", "for", "2h"], .duration(7200)),
            (["hold", "for", "30m"], .duration(1800)),
            (["hold", "for", "1h30m"], .duration(5400)),
            (["hold", "for", "1h30"], .duration(5400)),
            (["hold", "for", "24h"], .duration(86400)),
        ])
        func holdSendsItsSpan(arguments: [String], span: ManualHoldSpan) async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(holdReport(endsIn: 7140)) }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(arguments, makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.startManualHold(span)])
            #expect(capture.out == "Keep awake: on, 1 h 59 left\n")
        }

        @Test func holdUntilAClockTimeResolvesAgainstTheClock() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(holdReport(endsIn: 3600)) }
            defer { server.stop() }

            let code = await run(["hold", "until", "07:30"], makeEnvironment(socket: socket.path, capture: Capture()))

            #expect(code == 0)
            let expected = try #require(ManualHoldSpan.nextOccurrence(hour: 7, minute: 30, after: referenceDate))
            #expect(log.requests == [.startManualHold(.until(expected))])
            #expect(expected > referenceDate && expected.timeIntervalSince(referenceDate) <= 25 * 3600)
            let wire = String(decoding: try ControlWire.encodeLine(log.requests[0]), as: UTF8.self)
            #expect(wire.contains(#""cmd":"startManualHold""#) && wire.contains(#""until":""#))
        }

        @Test func holdOffStopsIt() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(holdReport(endsIn: nil)) }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["hold", "off"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.stopManualHold])
            // The fake still says "on until turned off": the CLI prints what the app reports.
            #expect(capture.out == "Keep awake: on until turned off\n")
        }

        @Test func holdOffConfirmsInBothLanguages() async throws {
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { _ in
                    .success(StatusReport(
                        app: .running, snapshot: .empty(at: referenceDate), now: referenceDate, policy: .initial, power: .unknown,
                        dryRun: false))
                }
                let capture = Capture()
                let code = await run(["hold", "off"], makeEnvironment(socket: socket.path, capture: capture, language: language))
                server.stop()
                #expect(code == 0)
                #expect(capture.out == language.strings.colon(language.strings.rowManualHold) + language.strings.manualHoldOff + "\n")
            }
        }

        @Test func holdSpeaksFrenchWhenAsked() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .success(holdReport(endsIn: 7140)) }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["hold", "for", "2h"], makeEnvironment(socket: socket.path, capture: capture, language: .french))

            let strings = Language.french.strings
            #expect(capture.out.contains(strings.rowManualHold))
            #expect(capture.out.contains(strings.manualHoldDetail(remaining: "1 h 59")))
        }

        @Test func holdJSONIsTheStatusWithItsManualHoldInEveryLanguage() async throws {
            var lines: [String] = []
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { _ in .success(holdReport(endsIn: 7140)) }
                let capture = Capture()
                let code = await run(["hold", "for", "2h", "--json"], makeEnvironment(socket: socket.path, capture: capture, language: language))
                server.stop()
                #expect(code == 0)
                #expect(capture.out.filter { $0 == "\n" }.count == 1)
                lines.append(capture.out)
            }
            #expect(Set(lines).count == 1)
            let object = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
            let hold = try #require(object["manualHold"] as? [String: Any])
            #expect(hold["active"] as? Bool == true)
            #expect(hold["secondsLeft"] as? Int == 7140)
            #expect(hold["detail"] as? String == "on, 1 h 59 left")
            #expect(hold["endsAt"] as? String != nil)
        }

        @Test func aHoldWithNoEndHasNullTimes() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .success(holdReport(endsIn: nil)) }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["hold", "on", "--json"], makeEnvironment(socket: socket.path, capture: capture))

            let hold = try #require(try json(capture)["manualHold"] as? [String: Any])
            #expect(hold["active"] as? Bool == true)
            #expect(hold["endsAt"] is NSNull)
            #expect(hold["secondsLeft"] is NSNull)
            #expect(hold["detail"] as? String == "on until turned off")
        }

        @Test func aDryRunWrapsTheHoldRequests() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in .success(holdReport(endsIn: 3600, dryRun: true)) }
            defer { server.stop() }
            var env = makeEnvironment(socket: socket.path, capture: Capture())
            env.dryRun = true

            _ = await run(["--dry-run", "hold", "for", "1h"], env)
            _ = await run(["--dry-run", "hold", "off"], env)

            #expect(log.requests == [
                ControlRequest.startManualHold(.duration(3600)).requiringDryRun(), ControlRequest.stopManualHold.requiringDryRun(),
            ])
        }

        @Test func aDryRunInstanceAnswersWithTheSimulationSuffix() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .success(holdReport(endsIn: 3600, dryRun: true)) }
            defer { server.stop() }
            let capture = Capture()
            var env = makeEnvironment(socket: socket.path, capture: capture)
            env.dryRun = true

            _ = await run(["--dry-run", "hold", "for", "1h"], env)

            #expect(capture.out == "Keep awake: on, 1 h 00 left (dry run)\n")
        }

        @Test(arguments: [
            ["hold"], ["hold", "for"], ["hold", "for", "30s"], ["hold", "for", "25h"], ["hold", "for", "0m"], ["hold", "for", "90"],
            ["hold", "until"], ["hold", "until", "25:00"], ["hold", "until", "7:5"], ["hold", "until", "noon"],
            ["hold", "on", "now"], ["hold", "soon"],
        ])
        func aBadHoldIsAUsageMistakeSentNowhere(arguments: [String]) async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log)
            defer { server.stop() }
            let capture = Capture()
            let launches = Locked(0)

            let code = await run(
                arguments, makeEnvironment(socket: socket.path, capture: capture, launchApp: { launches.withLock { $0 += 1 }; return true }))

            #expect(code == CLIExitCode.usage.rawValue)
            #expect(log.requests.isEmpty)
            #expect(launches.withLock { $0 } == 0)
            #expect(capture.out.isEmpty)
            #expect(capture.err.hasPrefix("lasttrack: "))
            #expect(capture.err.contains("usage:"))
        }

        @Test func theAppsRefusalIsRelayedWithItsExitCode() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .failure(.refused, "That time is more than 24 hours away.") }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["hold", "until", "07:30"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == CLIExitCode.refused.rawValue)
            #expect(capture.err.contains("more than 24 hours away"))
            #expect(capture.out.isEmpty)
        }

        @Test func anAppThatDoesNotKnowTheHoldExitsOne() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in .failure(.notImplemented, "not implemented yet: \(request.name).") }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["hold", "on"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == CLIExitCode.appUnreachable.rawValue)
            #expect(capture.err.contains("not implemented yet: startManualHold"))
        }

        @Test func holdStartsTheInstalledAppAndSaysSoWhenItIsNotInstalled() async throws {
            let capture = Capture()
            let code = await run(["hold", "on"], makeEnvironment(socket: TempSocket().path, capture: capture))
            #expect(code == CLIExitCode.appUnreachable.rawValue)
            #expect(capture.err.contains("not installed"))
            #expect(capture.out.isEmpty)
        }

        @Test func aHoldThatTimesOutPrintsTheStateReadAfterwards() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in
                if case .startManualHold = request { try? await Task.sleep(for: .seconds(30)) }
                return .success(holdReport(endsIn: 3600))
            }
            defer { server.stop() }
            let capture = Capture()
            var env = makeEnvironment(socket: socket.path, capture: capture)
            // Also the timeout of the status read that follows: three seconds, see CLITests.
            env.requestTimeout = 3

            let code = await offThePool { [env] in CLI.run(arguments: ["hold", "for", "1h"], environment: env) }

            #expect(code == CLIExitCode.maybeApplied.rawValue)
            #expect(capture.err.contains("may have been applied"))
            #expect(capture.out.contains("Keep awake: on, 1 h 00 left"))
        }
    }

    // MARK: Settings

    @Suite struct ConfigCommands {
        private func settings(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
            var settings = Settings.defaults
            change(&settings)
            return settings
        }

        private func reply(_ settings: Settings, app: AppPresence = .running) -> ControlResponse {
            .success(ConfigReport(app: app, settings: settings))
        }

        @Test func listWithTheAppShowsEverySettingBySection() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in self.reply(self.settings { $0.endAction = .sleep }) }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["config", "list"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.config])
            #expect(capture.out.hasPrefix("Last Track · settings\n"))
            for key in ConfigKey.allCases { #expect(capture.out.contains("  " + key.rawValue + " "), "missing \(key)") }
            for section in ConfigSection.allCases { #expect(capture.out.contains(section.title)) }
            let line = try #require(capture.out.split(separator: "\n").first { $0.contains("endAction") })
            #expect(line.contains("sleep") && line.contains("When everyone is done"))
            let cap = try #require(capture.out.split(separator: "\n").first { $0.contains("lidHoldCapHours") })
            #expect(cap.contains("12 h"))
        }

        @Test func listJSONIsTheReportInEveryLanguage() async throws {
            var lines: [String] = []
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { _ in self.reply(.defaults) }
                let capture = Capture()
                let code = await run(["config", "list", "--json"], makeEnvironment(socket: socket.path, capture: capture, language: language))
                server.stop()
                #expect(code == 0)
                #expect(capture.out.filter { $0 == "\n" }.count == 1)
                lines.append(capture.out)
            }
            #expect(Set(lines).count == 1)
            let object = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
            #expect(object["schema"] as? Int == 1)
            #expect(object["app"] as? String == "running")
            let values = try #require(object["settings"] as? [String: Any])
            #expect(Set(values.keys) == Set(ConfigKey.allCases.map(\.rawValue)))
            #expect(values["grace"] as? Int == 120)
            #expect(values["endAction"] as? String == "shutdown")
            #expect(values["notifications"] as? Bool == false)
            #expect(values["customAgentNames"] as? [String] == [])
            #expect(values["language"] as? String == "system")
        }

        @Test func listInFrenchUsesTheFrenchLabelsAndKeepsTheKeys() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in self.reply(.defaults) }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["config", "list"], makeEnvironment(socket: socket.path, capture: capture, language: .french))

            let strings = Language.french.strings
            #expect(capture.out.hasPrefix(strings.configListTitle(running: true) + "\n"))
            #expect(capture.out.contains(strings.configTitle(.grace)))
            #expect(capture.out.contains(strings.configSectionTitle(.power)))
            #expect(capture.out.contains("  grace "))
            #expect(!capture.out.contains("Wait before the countdown"))
        }

        @Test func withoutTheAppListAndGetReadTheSettingsFile() async throws {
            let socket = TempSocket()
            let capture = Capture()
            let stored = settings { $0.grace = 300; $0.customAgentNames = ["aider", "goose"] }
            let env = makeEnvironment(socket: socket.path, capture: capture, settings: { stored })

            let list = await run(["config", "list"], env)
            #expect(list == 0)
            #expect(capture.out.contains("app not running, read from the settings file"))
            #expect(capture.out.contains("5 min"))
            #expect(capture.out.contains("aider, goose"))

            let jsonCapture = Capture()
            let code = await run(
                ["config", "list", "--json"], makeEnvironment(socket: socket.path, capture: jsonCapture, settings: { stored }))
            #expect(code == 0)
            let object = try json(jsonCapture)
            #expect(object["app"] as? String == "notRunning")
            #expect((object["settings"] as? [String: Any])?["grace"] as? Int == 300)

            let get = Capture()
            _ = await run(["config", "get", "grace"], makeEnvironment(socket: socket.path, capture: get, settings: { stored }))
            #expect(get.out == "grace: 5 min\n")
            #expect(get.err.isEmpty)
        }

        @Test func withoutTheAppNothingIsLaunchedToReadSettings() async throws {
            let launches = Locked(0)
            let capture = Capture()
            let env = makeEnvironment(socket: TempSocket().path, capture: capture, launchApp: { launches.withLock { $0 += 1 }; return true })

            for arguments in [["config", "list"], ["config", "get", "endAction"]] {
                #expect(await run(arguments, env) == 0)
            }
            #expect(launches.withLock { $0 } == 0)
        }

        @Test func getPrintsOneSettingAsTextAndAsJSON() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { _ in self.reply(self.settings { $0.lidHoldCapHours = 0 }) }
            defer { server.stop() }

            let text = Capture()
            let code = await run(["config", "get", "lidHoldCapHours"], makeEnvironment(socket: socket.path, capture: text))
            #expect(code == 0)
            #expect(text.out == "lidHoldCapHours: no limit\n")

            let asJSON = Capture()
            _ = await run(["config", "get", "lidHoldCapHours", "--json"], makeEnvironment(socket: socket.path, capture: asJSON))
            #expect(asJSON.out == #"{"key":"lidHoldCapHours","value":0}"# + "\n")

            let french = Capture()
            _ = await run(["config", "get", "lidHoldCapHours"], makeEnvironment(socket: socket.path, capture: french, language: .french))
            #expect(french.out == fr("lidHoldCapHours : sans limite\n"))
            #expect(log.requests == [.config, .config, .config])
        }

        @Test func getAcceptsTheKeyInAnyCase() async throws {
            let capture = Capture()
            let code = await run(["config", "get", "ENDACTION", "--json"], makeEnvironment(socket: TempSocket().path, capture: capture))
            #expect(code == 0)
            #expect(capture.out == #"{"key":"endAction","value":"shutdown"}"# + "\n")
        }

        @Test(arguments: [
            ["config"], ["config", "list", "now"], ["config", "get"], ["config", "get", "nope"], ["config", "get", "grace", "extra"],
            ["config", "set"], ["config", "set", "grace"], ["config", "set", "nope", "1"], ["config", "set", "grace", "99999"],
            ["config", "set", "grace", "soon"], ["config", "set", "endAction", "reboot"], ["config", "set", "keepDisplayOn", "maybe"],
            ["config", "set", "lidHoldCapHours", "73"], ["config", "set", "batteryFloor", "-1"], ["config", "set", "batteryFloor", "0"],
            ["config", "set", "customAgentNames", "a b"],
            ["config", "set", "extraClaudeRoots", "relative/path"], ["config", "set", "grace", "10", "20"], ["config", "frob"],
        ])
        func aBadConfigCommandIsAUsageMistakeSentNowhere(arguments: [String]) async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log)
            defer { server.stop() }
            let capture = Capture()
            let launches = Locked(0)

            let code = await run(
                arguments, makeEnvironment(socket: socket.path, capture: capture, launchApp: { launches.withLock { $0 += 1 }; return true }))

            #expect(code == CLIExitCode.usage.rawValue)
            #expect(log.requests.isEmpty)
            #expect(launches.withLock { $0 } == 0)
            #expect(capture.out.isEmpty)
            #expect(capture.err.hasPrefix("lasttrack: "))
        }

        @Test func aBadValueNamesTheRuleInBothLanguages() async throws {
            for language in Language.allCases {
                let capture = Capture()
                let code = await run(
                    ["config", "set", "grace", "99999"], makeEnvironment(socket: TempSocket().path, capture: capture, language: language))
                #expect(code == CLIExitCode.usage.rawValue)
                let expected = Language.withLanguage(language) {
                    ConfigError.expectsNumber(key: .grace, min: 0, max: 3600).message
                }
                #expect(capture.err.contains(expected))
            }
        }

        @Test func aBatteryFloorUnderFiveIsRefusedWithItsRangeInBothLanguages() async throws {
            for language in Language.allCases {
                let capture = Capture()
                let code = await run(
                    ["config", "set", "batteryFloor", "0"], makeEnvironment(socket: TempSocket().path, capture: capture, language: language))
                #expect(code == CLIExitCode.usage.rawValue)
                let expected = Language.withLanguage(language) {
                    ConfigError.expectsNumber(key: .batteryFloor, min: 5, max: 95).message
                }
                #expect(capture.err.contains(expected))
            }
        }

        @Test func setSendsTheValidatedAssignmentAndPrintsTheNewValue() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { request in
                guard case .setConfig(let assignment) = request else { return .failure(.badRequest, "unexpected") }
                return self.reply(self.settings().applying(assignment))
            }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["config", "set", "grace", "300"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.setConfig(try ConfigAssignment(.grace, .number(300)))])
            #expect(capture.out == "grace: 5 min\n")
            #expect(capture.err.isEmpty)
        }

        @Test(arguments: [
            (["config", "set", "endAction", "sleep"], ConfigKey.endAction, ConfigValue.text("sleep")),
            (["config", "set", "keepDisplayOn", "on"], .keepDisplayOn, .bool(true)),
            (["config", "set", "lockOnLidClose", "no"], .lockOnLidClose, .bool(false)),
            (["config", "set", "lidHoldCapHours", "0"], .lidHoldCapHours, .number(0)),
            (["config", "set", "notifications", "true"], .notifications, .bool(true)),
            (["config", "set", "customAgentNames", "aider, goose"], .customAgentNames, .list(["aider", "goose"])),
            (["config", "set", "customAgentNames", ""], .customAgentNames, .list([])),
            (["config", "set", "extraClaudeRoots", "~/.claude-work,/tmp/profile"], .extraClaudeRoots, .list(["~/.claude-work", "/tmp/profile"])),
            (["config", "set", "language", "fr"], .language, .text("fr")),
            (["config", "set", "language", "system"], .language, .text("system")),
        ])
        func setMapsEachKindOfValue(arguments: [String], key: ConfigKey, value: ConfigValue) async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { request in
                guard case .setConfig(let assignment) = request else { return .failure(.badRequest, "unexpected") }
                return self.reply(self.settings().applying(assignment))
            }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(arguments + ["--json"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(log.requests == [.setConfig(try ConfigAssignment(key, value))])
            let entry = try ControlWire.decodeLine(ConfigEntry.self, from: Data(capture.out.utf8))
            #expect(entry == ConfigEntry(key: key, value: value))
            #expect(capture.out.filter { $0 == "\n" }.count == 1)
        }

        @Test func setInFrenchPrintsTheFrenchValueAndJSONStaysTheSame() async throws {
            var lines: [String] = []
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { request in
                    guard case .setConfig(let assignment) = request else { return .failure(.badRequest, "unexpected") }
                    return self.reply(self.settings().applying(assignment))
                }
                let text = Capture()
                _ = await run(["config", "set", "endAction", "sleep"], makeEnvironment(socket: socket.path, capture: text, language: language))
                let asJSON = Capture()
                _ = await run(["config", "set", "endAction", "sleep", "--json"], makeEnvironment(socket: socket.path, capture: asJSON, language: language))
                server.stop()
                let strings = language.strings
                #expect(text.out == strings.colon("endAction") + strings.endActionName(.sleep) + "\n")
                lines.append(asJSON.out)
            }
            #expect(Set(lines).count == 1)
        }

        @Test func aDryRunWrapsTheSetAndNotTheRead() async throws {
            let socket = TempSocket()
            let log = RequestLog()
            let server = try startServer(on: socket, log: log) { request in
                if case .setConfig(let assignment) = request.unwrapped {
                    return ControlResponse(
                        ok: true, status: sampleReport(dryRun: true), config: ConfigReport(app: .running, settings: self.settings().applying(assignment)))
                }
                return self.reply(.defaults)
            }
            defer { server.stop() }
            let capture = Capture()
            var env = makeEnvironment(socket: socket.path, capture: capture)
            env.dryRun = true

            let set = await run(["--dry-run", "config", "set", "grace", "10"], env)
            let get = await run(["--dry-run", "config", "get", "grace"], env)

            #expect(set == 0 && get == 0)
            let assignment = try ConfigAssignment(.grace, .number(10))
            #expect(log.requests == [ControlRequest.setConfig(assignment).requiringDryRun(), .config])
            #expect(capture.out == "grace: 10 s (dry run)\ngrace: 2 min\n")
            #expect(!capture.err.contains("warning"))
        }

        @Test func aRealRunAnsweredByADryRunWarnsAndStillPrints() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in
                guard case .setConfig(let assignment) = request else { return .failure(.badRequest, "unexpected") }
                return ControlResponse(
                    ok: true, status: sampleReport(dryRun: true), config: ConfigReport(app: .running, settings: self.settings().applying(assignment)))
            }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["config", "set", "grace", "10"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == 0)
            #expect(capture.err.contains("dry run"))
        }

        @Test func theAppsRefusalOfASetIsRelayedWithExitThree() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { _ in .failure(.refused, "The end action cannot change during the countdown.") }
            defer { server.stop() }
            let capture = Capture()

            let code = await run(["config", "set", "endAction", "sleep"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(code == CLIExitCode.refused.rawValue)
            #expect(capture.err.contains("cannot change during the countdown"))
            #expect(capture.out.isEmpty)
        }

        @Test func aSetNeedsTheAppAndNeverWritesTheSettingsFileItself() async throws {
            let written = Locked(0)
            let capture = Capture()
            let env = makeEnvironment(socket: TempSocket().path, capture: capture, settings: { written.withLock { $0 += 1 }; return .defaults })

            let code = await run(["config", "set", "grace", "10"], env)

            #expect(code == CLIExitCode.appUnreachable.rawValue)
            #expect(capture.err.contains("not installed"))
            #expect(capture.out.isEmpty)
            #expect(written.withLock { $0 } == 0)
        }

        @Test func aDryRunSetWithoutAnInstanceSaysSoAndLaunchesNothing() async throws {
            let launches = Locked(0)
            let capture = Capture()
            var env = makeEnvironment(socket: TempSocket().path, capture: capture, launchApp: { launches.withLock { $0 += 1 }; return true })
            env.dryRun = true

            let code = await run(["--dry-run", "config", "set", "grace", "10"], env)

            #expect(code == CLIExitCode.appUnreachable.rawValue)
            #expect(capture.err.contains("no dry-run instance is running"))
            #expect(launches.withLock { $0 } == 0)
        }

        @Test func anAppThatDoesNotKnowTheRequestIsReportedNotReplacedByTheFile() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in .failure(.notImplemented, "not implemented yet: \(request.name).") }
            defer { server.stop() }

            for arguments in [["config", "list"], ["config", "get", "grace"], ["config", "set", "grace", "10"]] {
                let capture = Capture()
                let code = await run(arguments, makeEnvironment(socket: socket.path, capture: capture))
                #expect(code == CLIExitCode.appUnreachable.rawValue)
                #expect(capture.err.contains("not implemented yet"))
                #expect(capture.out.isEmpty)
            }
        }

        @Test func anOlderAppThatDoesNotKnowTheRequestIsReplacedByTheFileForReadsOnly() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in .failure(.badRequest, "Unknown command: config.") }
        defer { server.stop() }
        var configured = Settings.defaults
        configured.grace = 300
        let stored = configured

        let list = Capture()
        let code = await run(["config", "list", "--json"], makeEnvironment(socket: socket.path, capture: list, settings: { stored }))
        #expect(code == 0)
        let object = try json(list)
        #expect(object["app"] as? String == "notRunning")
        #expect((object["settings"] as? [String: Any])?["grace"] as? Int == 300)

        let get = Capture()
        #expect(await run(["config", "get", "grace"], makeEnvironment(socket: socket.path, capture: get, settings: { stored })) == 0)
        #expect(get.out == "grace: 5 min\n")

        // A change is never faked: the old app cannot apply it.
        let set = Capture()
        let refused = await run(["config", "set", "grace", "10"], makeEnvironment(socket: socket.path, capture: set))
        #expect(refused == CLIExitCode.usage.rawValue)
        #expect(set.out.isEmpty)
    }

    @Test func aSetThatTimesOutSaysTheRequestMayHaveBeenApplied() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in
                if case .setConfig = request { try? await Task.sleep(for: .seconds(30)) }
                return self.reply(self.settings { $0.grace = 10 })
            }
            defer { server.stop() }
            let capture = Capture()
            var env = makeEnvironment(socket: socket.path, capture: capture)
            // Also the timeout of the status read that follows: three seconds, see CLITests.
            env.requestTimeout = 3

            let code = await offThePool { [env] in CLI.run(arguments: ["config", "set", "grace", "10"], environment: env) }

            #expect(code == CLIExitCode.maybeApplied.rawValue)
            #expect(capture.err.contains("may have been applied"))
            #expect(capture.out == "grace: 10 s\n")
        }
    }

    // MARK: Status, agents and doctor additions

    @Suite struct ReportAdditions {
        private func mixedSnapshot() -> Snapshot {
            Snapshot(takenAt: referenceDate, sessions: [
                AgentSession(id: "c", pid: 10, name: "api", status: .busy, since: referenceDate - 600, cwd: "/w/api", profile: ".claude"),
                AgentSession(
                    id: "x", pid: 11, name: "worker", status: .busy, since: referenceDate - 300, cwd: "/w/worker", kind: .codex,
                    source: .rollout),
                AgentSession(
                    id: "process-12", pid: 12, name: "aider", status: .busy, since: referenceDate - 120, cwd: "", kind: .other,
                    source: .process),
                AgentSession(
                    id: "w", pid: 13, name: "docs", status: .waiting, since: referenceDate - 60, cwd: "/w/docs", waitingFor: "input needed",
                    profile: ".claude-work"),
            ])
        }

        @Test func rowsCarryTheirToolWhenSeveralArePresent() {
            let text = CLIRender.status(sampleReport(snapshot: mixedSnapshot()))
            #expect(text.contains("api · CLAUDE · .claude"))
            #expect(text.contains("worker · CODEX"))
            #expect(text.contains("aider · OTHER · watched by its process"))
            #expect(text.contains("docs · CLAUDE · .claude-work"))
            let agents = CLIRender.agents(sampleReport(snapshot: mixedSnapshot()))
            #expect(agents.contains("worker · CODEX"))
        }

        @Test func rowsStayPlainWithOneToolAndOneProfile() {
            let snapshot = Snapshot(takenAt: referenceDate, sessions: [
                AgentSession(id: "c", pid: 10, name: "api", status: .busy, since: referenceDate - 600, cwd: "/w", profile: ".claude"),
                AgentSession(id: "d", pid: 14, name: "web", status: .busy, since: referenceDate - 500, cwd: "/w", profile: ".claude"),
            ])
            let text = CLIRender.status(sampleReport(snapshot: snapshot))
            #expect(!text.contains("CLAUDE"))
            #expect(!text.contains(".claude"))
        }

        @Test func aProcessOnlyAgentIsNamedByItsToolAndTimedSinceItsProcessStarted() {
            let snapshot = Snapshot(takenAt: referenceDate, sessions: [
                AgentSession(
                    id: "process-12", pid: 12, name: "gemini", status: .busy, since: referenceDate - 3700, cwd: "", kind: .other,
                    source: .process),
            ])
            let text = CLIRender.agents(sampleReport(snapshot: snapshot))
            #expect(text.contains("gemini · watched by its process"))
            #expect(text.contains("1 h 01"))
            let inFrench = french { CLIRender.agents(sampleReport(snapshot: snapshot)) }
            #expect(inFrench.contains("gemini · suivi par son processus"))
        }

        @Test func theFrenchBadgesAreTheDisplaysOwn() {
            let text = french { CLIRender.status(sampleReport(snapshot: mixedSnapshot())) }
            #expect(text.contains("worker · CODEX"))
            #expect(text.contains("aider · AUTRE"))
        }

        @Test func statusJSONCarriesToolSourceAndProfile() throws {
            let report = sampleReport(snapshot: mixedSnapshot())
            let data = try ControlWire.encodeLine(report)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let sessions = try #require(object["sessions"] as? [[String: Any]])
            let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0["id"] as! String, $0) })
            #expect(byID["c"]?["tool"] as? String == "claudeCode")
            #expect(byID["c"]?["source"] as? String == "sessionFile")
            #expect(byID["c"]?["profile"] as? String == ".claude")
            #expect(byID["x"]?["tool"] as? String == "codex")
            #expect(byID["x"]?["source"] as? String == "rollout")
            #expect(byID["x"]?["profile"] is NSNull)
            #expect(byID["process-12"]?["tool"] as? String == "other")
            #expect(byID["process-12"]?["source"] as? String == "process")
            let waiting = try #require((object["waiting"] as? [[String: Any]])?.first)
            #expect(waiting["tool"] as? String == "claudeCode")
            #expect(waiting["profile"] as? String == ".claude-work")
        }

        @Test func theStatusKeysOfEveryAdditionArePresentInSchemaOne() throws {
            var settings = Settings.defaults
            settings.endAction = .sleep
            settings.keepDisplayOn = true
            let report = StatusReport(
                app: .running, snapshot: .empty(at: referenceDate), now: referenceDate, settings: settings,
                policy: PolicyState(lidAwake: .holding, manualHold: ManualHold(startedAt: referenceDate, endsAt: referenceDate + 600), displayAssertionHeld: true),
                power: .unknown, dryRun: false)
            let object = try #require(JSONSerialization.jsonObject(with: try ControlWire.encodeLine(report)) as? [String: Any])
            #expect(object["schema"] as? Int == 1)
            #expect((object["lidAwake"] as? [String: Any])?["capHours"] as? Int == 12)
            #expect((object["shutdown"] as? [String: Any])?["endAction"] as? String == "sleep")
            #expect((object["manualHold"] as? [String: Any])?["secondsLeft"] as? Int == 600)
            #expect((object["display"] as? [String: Any])?["setting"] as? Bool == true)
            #expect((object["display"] as? [String: Any])?["held"] as? Bool == true)
            #expect((object["power"] as? [String: Any])?["externalDisplayConnected"] as? Bool == false)
            for key in ["generatedAt", "dryRun", "work", "idleSleep", "sessions", "waiting"] { #expect(object[key] != nil, "\(key)") }
        }

        @Test func statusShowsTheHoldTheLimitAndTheDisplayWhileTheyApply() {
            var settings = Settings.defaults
            settings.lidHoldCapHours = 6
            let report = StatusReport(
                app: .running, snapshot: .empty(at: referenceDate), now: referenceDate, settings: settings,
                policy: PolicyState(
                    lidAwake: .holding, manualHold: ManualHold(startedAt: referenceDate, endsAt: referenceDate + 7140),
                    displayAssertionHeld: true),
                power: .unknown, dryRun: false)
            let text = CLIRender.status(report)
            #expect(text.contains("Keep awake  on, 1 h 59 left"))
            #expect(text.contains("time limit 6 h"))
            #expect(text.contains("display kept on: agents at work"))

            let inFrench = french { CLIRender.status(report) }
            #expect(inFrench.contains(Language.french.strings.rowManualHold))
            #expect(inFrench.contains(Language.french.strings.lidCapNote(hours: 6)))
            #expect(inFrench.contains(Language.french.strings.displayHeldLine))
        }

        @Test func statusSaysNothingOfAHoldThatIsOffOrADisplayThatIsNotHeld() {
            let text = CLIRender.status(sampleReport())
            #expect(!text.contains("Keep awake"))
            #expect(!text.contains("display kept on"))
            // The lid switch is off in a fresh state: no limit is mentioned for a switch that is off.
            #expect(!text.contains("time limit"))
        }

        @Test func theLidRowSaysWhenThereIsNoTimeLimit() {
            var settings = Settings.defaults
            settings.lidHoldCapHours = 0
            let report = StatusReport(
                app: .running, snapshot: .empty(at: referenceDate), now: referenceDate, settings: settings,
                policy: PolicyState(lidAwake: .holding), power: .unknown, dryRun: false)
            #expect(CLIRender.status(report).contains("no time limit"))
        }

        // MARK: Doctor

        private func doctorReport(
            authorization: NotificationAuthorization? = .authorized, roots: [String] = ["/h/.claude", "/h/.claude-work"],
            password: Bool? = true, notes: [String] = []
        ) -> DoctorReport {
            DoctorReport(
                privilegeRule: .installed, appleEventPermission: .granted, loginItem: .enabled, appVersion: "1", cliVersion: "1",
                macOSVersion: "26.6.1", claudeVersion: nil, dryRun: false, ownsSleepDisabled: false, notes: notes,
                notificationAuthorization: authorization, claudeRoots: roots, passwordRequiredImmediately: password)
        }

        @Test func doctorListsTheRootsTheNotificationStateAndThePasswordSetting() {
            func squeezed(_ text: String) -> String { text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }
            let text = squeezed(CLIRender.doctor(doctorReport()))
            #expect(text.contains("Claude Code folders /h/.claude, /h/.claude-work"))
            #expect(text.contains("Notifications allowed"))
            #expect(text.contains("Password after sleep asked at once"))
            let delayed = CLIRender.doctor(doctorReport(password: false))
            #expect(delayed.contains("asked after a delay"))
            let inFrench = french { CLIRender.doctor(doctorReport(authorization: .denied)) }
            let strings = Language.french.strings
            #expect(inFrench.contains(strings.rowClaudeRoots))
            #expect(inFrench.contains(strings.notificationAuthorizationStatus(.denied)))
            #expect(inFrench.contains(strings.passwordAfterSleep(true)))
        }

        @Test func doctorOmitsWhatTheAppCouldNotRead() {
            let text = CLIRender.doctor(doctorReport(authorization: nil, roots: [], password: nil))
            #expect(!text.contains("Claude Code folders"))
            #expect(!text.contains("Notifications"))
            #expect(!text.contains("Password after sleep"))
        }

        @Test(arguments: NotificationAuthorization.allCases)
        func doctorSaysEveryAuthorizationState(state: NotificationAuthorization) {
            #expect(CLIRender.doctor(doctorReport(authorization: state)).contains(Language.english.strings.notificationAuthorizationStatus(state)))
        }

        @Test func doctorJSONKeepsItsNewKeysInEveryLanguage() async throws {
            var lines: [String] = []
            for language in Language.allCases {
                let socket = TempSocket()
                let server = try startServer(on: socket) { request in
                    if case .config = request { return .success(ConfigReport(app: .running, settings: .defaults)) }
                    return .success(self.doctorReport(password: true))
                }
                let capture = Capture()
                let code = await run(["doctor", "--json"], makeEnvironment(socket: socket.path, capture: capture, language: language))
                server.stop()
                #expect(code == 0)
                lines.append(capture.out)
            }
            #expect(Set(lines).count == 1)
            let object = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
            #expect(object["notificationAuthorization"] as? String == "authorized")
            #expect(object["claudeRoots"] as? [String] == ["/h/.claude", "/h/.claude-work"])
            #expect(object["passwordRequiredImmediately"] as? Bool == true)
        }

        @Test func doctorWarnsWhenTheLockWaitsForNoPasswordButNotWhenTheLockIsOff() async throws {
            for (lockOn, expectNote) in [(true, true), (false, false)] {
                let socket = TempSocket()
                var configured = Settings.defaults
                configured.lockOnLidClose = lockOn
                let settings = configured
                let server = try startServer(on: socket) { request in
                    if case .config = request { return .success(ConfigReport(app: .running, settings: settings)) }
                    return .success(self.doctorReport(password: false))
                }
                let text = Capture()
                _ = await run(["doctor"], makeEnvironment(socket: socket.path, capture: text))
                let asJSON = Capture()
                _ = await run(["doctor", "--json"], makeEnvironment(socket: socket.path, capture: asJSON, language: .french))
                server.stop()

                let note = Language.english.strings.lockWithoutPasswordNote
                #expect(text.out.contains(note) == expectNote)
                // JSON notes are English whatever the language.
                #expect(asJSON.out.contains(#""notes":["#) && asJSON.out.contains(note.prefix(40)) == expectNote)
            }
        }

        @Test func doctorDoesNotRepeatANoteTheAppAlreadyGave() async throws {
            let socket = TempSocket()
            let note = Language.english.strings.lockWithoutPasswordNote
            let server = try startServer(on: socket) { request in
                if case .config = request { return .success(ConfigReport(app: .running, settings: .defaults)) }
                return .success(self.doctorReport(password: false, notes: [note]))
            }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["doctor"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(capture.out.components(separatedBy: note).count == 2)
        }

        @Test func doctorStaysSilentAboutTheLockWhenThePasswordIsAskedAtOnce() async throws {
            let socket = TempSocket()
            let server = try startServer(on: socket) { request in
                if case .config = request { return .success(ConfigReport(app: .running, settings: .defaults)) }
                return .success(self.doctorReport(password: true))
            }
            defer { server.stop() }
            let capture = Capture()

            _ = await run(["doctor"], makeEnvironment(socket: socket.path, capture: capture))

            #expect(!capture.out.contains(Language.english.strings.lockWithoutPasswordNote))
        }
    }
}

@Suite struct SettingsFileForTheClient {
    @Test func aDryRunReadsItsOwnStoreAndNeverTheInstalledAppsDomain() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lt-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = LastTrackPaths(home: folder, dryRun: true, supportDirectory: folder)
        let suite = try #require(paths.overriddenSettingsSuite)
        let store = try #require(UserDefaults(suiteName: suite))
        var settings = Settings.defaults
        settings.grace = 45
        settings.endAction = .sleep
        settings.save(to: store)

        let read = Settings.load(from: CLIEnvironment.settingsDefaults(paths: paths))

        #expect(read.grace == 45 && read.endAction == .sleep)
        // Without the override the dry-run domain is a named one, not the installed app's.
        let plain = LastTrackPaths(home: folder, dryRun: true)
        #expect(CLIEnvironment.settingsDefaults(paths: plain) !== UserDefaults.standard)
        // Real mode inside the app bundle is `.standard`.
        let real = LastTrackPaths(home: folder)
        #expect(CLIEnvironment.settingsDefaults(paths: real, mainBundleIdentifier: LastTrackVersion.bundleIdentifier) === UserDefaults.standard)
    }
}
