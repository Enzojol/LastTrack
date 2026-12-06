@testable import AgentWakeControl
import AgentWakeCore
import Foundation
import Synchronization
import Testing

@Suite struct CLITests {
    // MARK: Without the app

    @Test func statusWithoutAppScansLocallyAndSaysSo() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, snapshot: { .sampleBusyNight(now: referenceDate) })

        let code = await offThePool { CLI.run(arguments: ["status"], environment: env) }

        #expect(code == 0)
        #expect(capture.err.isEmpty)
        #expect(capture.out.contains("app non lancée"))
        #expect(capture.out.contains("12 agents au travail · 2 sessions"))
        #expect(capture.out.contains("Application AgentWake pour Mac"))
        #expect(!capture.out.contains("Extinction"))
    }

    @Test func statusJsonWithoutAppIsOneStableLine() async throws {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, snapshot: { .sampleBusyNight(now: referenceDate) })

        let code = await offThePool { CLI.run(arguments: ["status", "--json"], environment: env) }

        #expect(code == 0)
        #expect(capture.out.hasSuffix("}\n"))
        #expect(capture.out.filter { $0 == "\n" }.count == 1)
        let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
        #expect(object["app"] as? String == "notRunning")
        #expect(object["schema"] as? Int == 1)
        #expect(object["lidAwake"] is NSNull)
        #expect(object["shutdown"] is NSNull)
        #expect(object["power"] is NSNull)
        #expect((object["work"] as? [String: Any])?["present"] as? Bool == true)
        let report = try ControlWire.decodeLine(StatusReport.self, from: Data(capture.out.utf8))
        #expect(report.app == .notRunning)
        #expect(report.sessions.count == 2)
    }

    @Test func statusWithAppReportsTheAppsState() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in .success(sampleReport(dryRun: true)) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, snapshot: { Issue.record("must not scan"); return .empty(at: referenceDate) })

        let code = await offThePool { CLI.run(arguments: ["status"], environment: env) }

        #expect(code == 0)
        #expect(capture.out.contains("app en marche · simulation"))
        #expect(capture.out.contains("Extinction   désarmé"))
        #expect(capture.out.contains("Capot fermé  inactif"))
        #expect(capture.out.contains("Énergie      Secteur · température normale"))
    }

    @Test func agentsJsonKeepsOnlySessionsAndWaiting() async throws {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, snapshot: { .sampleBusyNight(now: referenceDate) })

        let code = await offThePool { CLI.run(arguments: ["agents", "--json"], environment: env) }

        #expect(code == 0)
        let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["schema", "app", "generatedAt", "agentCount", "sessions", "waiting"])
        #expect(object["agentCount"] as? Int == 12)
        #expect((object["sessions"] as? [[String: Any]])?.count == 2)
        #expect((object["waiting"] as? [[String: Any]])?.count == 1)
    }

    @Test func agentsHumanOutputIsAlignedAndTruncates() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, snapshot: { .sampleBusyNight(now: referenceDate) })

        _ = await offThePool { CLI.run(arguments: ["agents"], environment: env) }

        let expected = """
            AU TRAVAIL
              Application AgentWake pour Mac                     1 h 04
                ↳ build:scan · Build                             1 h 01
                ↳ build:policy · Build                           58 min
                ↳ build:power · Build                            57 min
                ↳ build:control · Build                          55 min
                ↳ build:ui · Build                               52 min
                ↳ + 4 autres
              Refonte du portfolio · 1 commande en arrière-plan  12 min
                ↳ audit des liens                                 4 min

            EN ATTENTE
              Gym tracker                                               3 min  attend une réponse

            """
        #expect(capture.out == expected)
    }

    @Test func agentsWhenNobodyWorks() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["agents"], environment: env) }

        #expect(code == 0)
        #expect(capture.out == "Personne au travail.\n")
    }

    // MARK: Switches

    @Test func awakeOnAlwaysSendsTheScopeAndPrintsTheResult() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log) { _ in
            .success(sampleReport(policy: PolicyState(lidAwake: .holding)))
        }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["awake", "on", "--always"], environment: env) }

        #expect(code == 0)
        #expect(log.requests == [.setLidAwake(on: true, scope: .always)])
        #expect(capture.out == "Rester éveillé capot fermé : actif (pendant le travail des agents)\n")
    }

    @Test func awakeIdleOffSendsTheSettingAndPrintsTheResult() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log) { _ in
            var report = sampleReport(policy: PolicyState(idleAwake: .off))
            report.idleSleep?.setting = false
            return .success(report)
        }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["awake", "idle", "off"], environment: env) }

        #expect(code == 0)
        #expect(log.requests == [.setKeepAwakeWhileWorking(on: false)])
        #expect(capture.out.hasPrefix("Empêcher la veille pendant le travail : désactivé · réglage coupé"))
    }

    @Test func aDryRunAwakeIdleIsWrappedForTheDryRunInstance() {
        #expect(ControlRequest.setKeepAwakeWhileWorking(on: true).requiringDryRun()
            == .requiringDryRun(.setKeepAwakeWhileWorking(on: true)))
    }

    @Test func statusSaysWhenIdleSleepIsPrevented() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in
            .success(sampleReport(policy: PolicyState(idleAssertionHeld: true, idleAwake: .holding)))
        }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["status"], environment: env) }

        #expect(code == 0)
        #expect(capture.out.contains("Veille auto  veille automatique empêchée : agents au travail"))
    }

    @Test func awakeOffSendsNoScope() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }
        let env = makeEnvironment(socket: socket.path, capture: Capture())

        let code = await offThePool { CLI.run(arguments: ["awake", "off"], environment: env) }

        #expect(code == 0)
        #expect(log.requests == [.setLidAwake(on: false, scope: nil)])
    }

    @Test func missingPermissionExitsThreeWithTheAppsMessage() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in
            .failure(.permissionMissing, "Autorisation requise : installe la règle depuis l'app.")
        }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["awake", "on"], environment: env) }

        #expect(code == CLIExitCode.refused.rawValue)
        #expect(capture.out.isEmpty)
        #expect(capture.err == "agentwake : Autorisation requise : installe la règle depuis l'app.\n")
    }

    @Test func shutdownArmSendsGraceAndWarns() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let armed = PolicyState(shutdown: .armed(grace: 300, workSeen: true, idleSince: nil))
        let server = try startServer(on: socket, log: log) { _ in .success(sampleReport(policy: armed)) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["shutdown", "arm", "--grace", "300"], environment: env) }

        #expect(code == 0)
        #expect(log.requests == [.armShutdown(grace: 300)])
        #expect(capture.out.contains("armé, extinction 5 min après le dernier agent"))
        #expect(capture.out.contains("Le Mac s'éteindra après le dernier agent"))
    }

    @Test func shutdownDisarmAndCancelMapToTheirRequests() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let first = await offThePool { CLI.run(arguments: ["shutdown", "disarm"], environment: env) }
        let second = await offThePool { CLI.run(arguments: ["shutdown", "cancel"], environment: env) }

        #expect(first == 0 && second == 0)
        #expect(log.requests == [.disarmShutdown, .cancelCountdown])
        #expect(!capture.out.contains("s'éteindra"))
    }

    @Test func switchJsonIsTheResultingStatus() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket)
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["shutdown", "disarm", "--json"], environment: env) }

        #expect(code == 0)
        #expect(try ControlWire.decodeLine(StatusReport.self, from: Data(capture.out.utf8)).app == .running)
    }

    @Test func switchWithoutAppAndNothingInstalledExitsOne() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture, launchApp: { false })

        let code = await offThePool { CLI.run(arguments: ["awake", "on"], environment: env) }

        #expect(code == CLIExitCode.appUnreachable.rawValue)
        #expect(capture.err.contains("n'est pas installée"))
    }

    @Test func switchStartsTheInstalledAppThenRetries() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let serverBox = Mutex<ControlServer?>(nil)
        let launches = Mutex(0)
        let sleeps = Mutex(0)
        let capture = Capture()
        let env = makeEnvironment(
            socket: socket.path, capture: capture,
            sleep: { _ in
                // The app "comes up" on the second wait.
                if sleeps.withLock({ $0 += 1; return $0 }) == 2 {
                    let server = ControlServer(socketPath: socket.path) { request in log.add(request); return .success(sampleReport()) }
                    try? server.start()
                    serverBox.withLock { $0 = server }
                }
            },
            launchApp: { launches.withLock { $0 += 1 }; return true })
        defer { serverBox.withLock { $0 }?.stop() }

        let code = await offThePool { CLI.run(arguments: ["shutdown", "disarm"], environment: env) }

        #expect(code == 0)
        #expect(launches.withLock { $0 } == 1)
        #expect(log.requests == [.disarmShutdown])
    }

    @Test func appThatNeverComesUpGivesUpAfterTheAttempts() async {
        let socket = TempSocket()
        let capture = Capture()
        let sleeps = Mutex(0)
        let env = makeEnvironment(socket: socket.path, capture: capture, sleep: { _ in sleeps.withLock { $0 += 1 } }, launchApp: { true })

        let code = await offThePool { CLI.run(arguments: ["awake", "on"], environment: env) }

        #expect(code == 1)
        #expect(sleeps.withLock { $0 } == 3)
        #expect(capture.err.contains("ne répond pas"))
    }

    @Test func aHungAppIsReportedAsTimeoutNotLaunchedAgain() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in
            try? await Task.sleep(for: .seconds(2))
            return .success(sampleReport())
        }
        defer { server.stop() }
        let capture = Capture()
        var env = makeEnvironment(socket: socket.path, capture: capture, launchApp: { Issue.record("must not relaunch"); return true })
        env.requestTimeout = 0.3

        let code = await offThePool { [env] in CLI.run(arguments: ["awake", "on"], environment: env) }

        // The request may have been applied, and the status asked afterwards hangs too.
        #expect(code == CLIExitCode.maybeApplied.rawValue)
        #expect(capture.err.contains("délai dépassé, état inconnu, la requête a peut-être été appliquée"))
        #expect(capture.out.isEmpty)
    }

    @Test(arguments: [false, true])
    func anArmWithAnotherGraceOnAnArmedMacSaysTheGraceWasIgnored(json: Bool) async throws {
        let socket = TempSocket()
        let armed = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: nil))
        let server = try startServer(on: socket) { _ in .success(sampleReport(policy: armed)) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let arguments = ["shutdown", "arm", "--grace", "10"] + (json ? ["--json"] : [])
        let code = await offThePool { CLI.run(arguments: arguments, environment: env) }

        #expect(code == 0)
        if json {
            #expect(capture.out.filter { $0 == "\n" }.count == 1)
            let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
            #expect(object["graceIgnored"] as? Bool == true)
            #expect((object["shutdown"] as? [String: Any])?["graceSeconds"] as? Int == 120)
            #expect(object["schema"] as? Int == 1)
            #expect(capture.err.contains("déjà armé (délai 2 min), --grace 10 ignoré"))
        } else {
            #expect(capture.out.contains("déjà armé (délai 2 min), --grace 10 ignoré\n"))
        }
    }

    @Test func anArmWhoseGraceIsKeptSaysNothingMore() async throws {
        let socket = TempSocket()
        let armed = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: nil))
        let server = try startServer(on: socket) { _ in .success(sampleReport(policy: armed)) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["shutdown", "arm", "--grace", "120", "--json"], environment: env) }
        #expect(code == 0)
        let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
        #expect(object["graceIgnored"] as? Bool == false)

        let plain = Capture()
        _ = await offThePool { CLI.run(arguments: ["shutdown", "arm"], environment: makeEnvironment(socket: socket.path, capture: plain)) }
        #expect(!plain.out.contains("ignoré"))
    }

    @Test(arguments: [false, true])
    func anArmThatTimesOutPrintsTheStateReadAfterwards(json: Bool) async throws {
        let socket = TempSocket()
        let armed = PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: nil))
        let server = try startServer(on: socket) { request in
            if case .armShutdown = request { try? await Task.sleep(for: .seconds(2)) }
            return .success(sampleReport(policy: armed))
        }
        defer { server.stop() }
        let capture = Capture()
        var env = makeEnvironment(socket: socket.path, capture: capture)
        env.requestTimeout = 0.3

        let arguments = ["shutdown", "arm"] + (json ? ["--json"] : [])
        let code = await offThePool { [env] in CLI.run(arguments: arguments, environment: env) }

        #expect(code == CLIExitCode.maybeApplied.rawValue)
        #expect(code != CLIExitCode.appUnreachable.rawValue)
        #expect(capture.err.contains("délai dépassé, la requête a peut-être été appliquée"))
        if json {
            let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
            #expect((object["shutdown"] as? [String: Any])?["state"] as? String == "armed")
        } else {
            #expect(capture.out.hasPrefix(Wording.shutdownSwitchTitle + " : armé"))
        }
    }

    // MARK: Wait

    @Test func waitReturnsOnceTheLocalScanIsQuiet() async {
        let socket = TempSocket()
        let capture = Capture()
        let clock = ManualWallClock(referenceDate)
        let polls = Mutex(0)
        let env = makeEnvironment(
            socket: socket.path, capture: capture,
            snapshot: {
                let n = polls.withLock { $0 += 1; return $0 }
                return n < 3 ? .sampleBusyNight(now: clock.now()) : .empty(at: clock.now())
            },
            now: { clock.now() }, sleep: { clock.advance(by: $0) })

        let code = await offThePool { CLI.run(arguments: ["wait"], environment: env) }

        #expect(code == 0)
        #expect(polls.withLock { $0 } == 3)
        #expect(capture.out == "Plus personne au travail.\n")
    }

    @Test func waitTimesOutWithExitOne() async {
        let socket = TempSocket()
        let capture = Capture()
        let clock = ManualWallClock(referenceDate)
        let env = makeEnvironment(
            socket: socket.path, capture: capture,
            snapshot: { .sampleBusyNight(now: clock.now()) }, now: { clock.now() }, sleep: { clock.advance(by: $0) })

        let code = await offThePool { CLI.run(arguments: ["wait", "--timeout", "10"], environment: env) }

        #expect(code == 1)
        #expect(capture.out.isEmpty)
        #expect(capture.err.contains("délai dépassé"))
        #expect(clock.now().timeIntervalSince(referenceDate) >= 10)
    }

    @Test func waitCountsAWaitingSessionOnlyWhilePatienceLasts() async {
        let socket = TempSocket()
        let waitingOnly = Snapshot(takenAt: referenceDate, sessions: [
            AgentSession(id: "w", pid: 1, name: "w", status: .waiting, since: referenceDate - 30, cwd: "/")
        ])
        let capture = Capture()
        let clock = ManualWallClock(referenceDate)
        let env = makeEnvironment(
            socket: socket.path, capture: capture, snapshot: { waitingOnly }, now: { clock.now() },
            sleep: { _ in clock.advance(by: 100) })

        // Default patience is 600 s: 30 s in, so work is present until about 570 s later.
        let code = await offThePool { CLI.run(arguments: ["wait"], environment: env) }

        #expect(code == 0)
        #expect(clock.now().timeIntervalSince(referenceDate) >= 570)
    }

    @Test func waitTrustsTheAppWhenItAnswers() async throws {
        let socket = TempSocket()
        let answers = Mutex(0)
        let server = try startServer(on: socket) { _ in
            let n = answers.withLock { $0 += 1; return $0 }
            return .success(sampleReport(snapshot: n < 3 ? .sampleBusyNight(now: referenceDate) : .empty(at: referenceDate)))
        }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(
            socket: socket.path, capture: capture, snapshot: { Issue.record("must not scan"); return .empty(at: referenceDate) })

        let code = await offThePool { CLI.run(arguments: ["wait", "--timeout", "30"], environment: env) }

        #expect(code == 0)
        #expect(answers.withLock { $0 } == 3)
    }

    // MARK: Doctor

    @Test func doctorPrintsTheAppsReport() async throws {
        let socket = TempSocket()
        let doctor = DoctorReport(
            privilegeRule: .missing, appleEventPermission: .wouldPrompt, loginItem: .disabled, appVersion: "0.1.0",
            cliVersion: "0.1.0", macOSVersion: "26.6.1", claudeVersion: "2.1.337", dryRun: false, ownsSleepDisabled: false,
            notes: ["Aucune règle sudoers."])
        let server = try startServer(on: socket) { _ in .success(doctor) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["doctor"], environment: env) }

        #expect(code == 0)
        let expected = """
            AgentWake · diagnostic

              Règle sudoers            absente
              Événement Apple          pas encore accordé : demandé quand vous armez l'extinction
              Lancer au démarrage      désactivé
              Veille bloquée par nous  non
              Remise à zéro au boot    absente
              Simulation               non
              Version de l'app         0.1.0
              Version du CLI           0.1.0
              macOS                    26.6.1
              Claude Code              2.1.337

              - Aucune règle sudoers.

            """
        #expect(capture.out == expected)
    }

    @Test func doctorJsonIsTheDoctorReport() async throws {
        let socket = TempSocket()
        let doctor = DoctorReport(
            privilegeRule: .installed, appleEventPermission: .granted, loginItem: .enabled, appVersion: "0.1.0",
            cliVersion: "0.1.0", macOSVersion: "26.6.1", claudeVersion: nil, dryRun: true, ownsSleepDisabled: true)
        let server = try startServer(on: socket) { _ in .success(doctor) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["doctor", "--json"], environment: env) }

        #expect(code == 0)
        #expect(try ControlWire.decodeLine(DoctorReport.self, from: Data(capture.out.utf8)) == doctor)
    }

    @Test func doctorWithoutAppSaysWhatItKnowsAndExitsOne() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["doctor"], environment: env) }

        #expect(code == 1)
        #expect(capture.out.contains("Version du CLI  0.1.0"))
        #expect(capture.out.contains("macOS           26.6.1"))
        #expect(capture.err.contains("l'app n'est pas lancée"))
    }

    // MARK: Plumbing

    @Test func usageErrorsExitTwoOnStderrOnly() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["shutdown", "now"], environment: env) }

        #expect(code == CLIExitCode.usage.rawValue)
        #expect(capture.out.isEmpty)
        #expect(capture.err.hasPrefix("agentwake : « shutdown » attend arm, disarm ou cancel"))
        #expect(capture.err.contains("usage :"))
    }

    @Test func helpDocumentsEveryCommandFlagAndExitCode() async {
        let socket = TempSocket()
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["--help"], environment: env) }

        #expect(code == 0)
        for needle in [
            "status [--json]", "agents [--json]", "awake on|off [--always]", "shutdown arm [--grace", "shutdown disarm",
            "shutdown cancel", "wait [--timeout", "doctor", "--version", "--json", "--grace", "--timeout",
            "0  ok", "1  app injoignable", "2  usage", "3  refusé", "éteint vraiment le Mac",
        ] {
            #expect(capture.out.contains(needle), "help is missing \(needle)")
        }
        #expect(capture.err.isEmpty)
    }

    @Test func versionPrints() async {
        let capture = Capture()
        let env = makeEnvironment(socket: TempSocket().path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["--version"], environment: env) }

        #expect(code == 0)
        #expect(capture.out == "agentwake \(AgentWakeVersion.current)\n")
    }

    // MARK: Dry run

    @Test func aDryRunWithoutADryRunInstanceNeverLaunchesTheAppAndExitsOne() async {
        let socket = TempSocket()
        let capture = Capture()
        let launches = Mutex(0)
        var env = makeEnvironment(socket: socket.path, capture: capture, launchApp: { launches.withLock { $0 += 1 }; return true })
        env.dryRun = true

        for arguments in [["--dry-run", "shutdown", "arm"], ["awake", "on", "--dry-run"], ["--dry-run", "doctor"]] {
            let code = await offThePool { [env] in CLI.run(arguments: arguments, environment: env) }
            #expect(code == CLIExitCode.appUnreachable.rawValue)
        }
        #expect(launches.withLock { $0 } == 0)
        #expect(capture.err.contains("aucune instance dry-run lancée"))
    }

    @Test func aDryRunSendsSwitchesWithTheDryRunRequirement() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log) { _ in .success(sampleReport(dryRun: true)) }
        defer { server.stop() }
        let capture = Capture()
        var env = makeEnvironment(socket: socket.path, capture: capture)
        env.dryRun = true

        let arm = await offThePool { [env] in CLI.run(arguments: ["--dry-run", "shutdown", "arm", "--grace", "30"], environment: env) }
        let status = await offThePool { [env] in CLI.run(arguments: ["status", "--dry-run", "--json"], environment: env) }

        #expect(arm == 0 && status == 0)
        #expect(log.requests == [ControlRequest.armShutdown(grace: 30).requiringDryRun(), .status])
        #expect(log.requests.first?.requireDryRun == true)
        #expect(!capture.err.contains("attention"))
    }

    @Test func aDryRunFlagWithARealEnvironmentSendsNothing() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["--dry-run", "shutdown", "arm"], environment: env) }

        #expect(code == CLIExitCode.usage.rawValue)
        #expect(log.requests.isEmpty)
    }

    @Test func aRealCommandAnsweredByADryRunInstanceWarns() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in .success(sampleReport(dryRun: true)) }
        defer { server.stop() }
        let capture = Capture()
        let env = makeEnvironment(socket: socket.path, capture: capture)

        let code = await offThePool { CLI.run(arguments: ["shutdown", "disarm"], environment: env) }

        #expect(code == 0)
        #expect(capture.err.contains("simulation (dry-run)"))
    }
}

@Test func statusSaysWhyTheShutdownWaitsWhenTheScanIsUncertainOrBlind() {
    let clean = CLIRender.status(sampleReport())
    #expect(!clean.contains("Attention"))

    let uncertain = CLIRender.status(sampleReport(snapshot: Snapshot(takenAt: referenceDate, sessions: [], unrecognizedSessionCount: 1)))
    #expect(uncertain.contains("1 session à l'état inconnu (format de session non reconnu ?) : l'extinction attend"))

    let blind = CLIRender.status(sampleReport(snapshot: Snapshot(takenAt: referenceDate, sessions: [], scanFailed: true)))
    #expect(blind.contains("lecture des sessions impossible : l'extinction attend"))
}

private func armReply(_ consent: AutomationConsent) -> ControlResponse {
    var response = ControlResponse.success(sampleReport())
    response.automationConsent = consent
    response.warning = consent.warning
    return response
}

@Test func anArmReplyWithAConsentWarningIsPrintedForTheOwner() async throws {
    let socket = TempSocket()
    let server = try startServer(on: socket) { _ in armReply(.requested) }
    defer { server.stop() }
    let capture = Capture()
    let env = makeEnvironment(socket: socket.path, capture: capture)

    let code = await offThePool { CLI.run(arguments: ["shutdown", "arm"], environment: env) }

    #expect(code == 0)
    #expect(capture.out.hasSuffix("Attention : autorisation d’automatisation demandée : répondez à la fenêtre\n"))
}

@Test func withJSONTheWarningGoesToStandardErrorAndStdoutStaysOneLine() async throws {
    let socket = TempSocket()
    let server = try startServer(on: socket) { _ in armReply(.denied) }
    defer { server.stop() }
    let capture = Capture()
    let env = makeEnvironment(socket: socket.path, capture: capture)

    let code = await offThePool { CLI.run(arguments: ["shutdown", "arm", "--json"], environment: env) }

    #expect(code == 0)
    #expect(capture.out.split(separator: "\n").count == 1)
    #expect(capture.err.contains(AutomationConsent.deniedWarning))
}

@Test func theConsentFieldsTravelOnlyOnArmReplies() throws {
    let plain = String(decoding: try ControlWire.encodeLine(ControlResponse.success(sampleReport())), as: UTF8.self)
    #expect(!plain.contains("automationConsent"))
    let armed = try ControlWire.encodeLine(armReply(.denied))
    #expect(String(decoding: armed, as: UTF8.self).contains(#""automationConsent":"denied""#))
    let decoded = try ControlWire.decodeLine(ControlResponse.self, from: armed)
    #expect(decoded.automationConsent == .denied)
    #expect(decoded.warning == AutomationConsent.deniedWarning)
}

@Test func doctorSaysWhatAMissingConsentMeans() {
    func report(_ permission: AppleEventPermission) -> DoctorReport {
        DoctorReport(
            privilegeRule: .installed, appleEventPermission: permission, loginItem: .enabled, appVersion: "1",
            cliVersion: "1", macOSVersion: "26.6.1", claudeVersion: nil, dryRun: false, ownsSleepDisabled: false)
    }
    #expect(CLIRender.doctor(report(.denied)).contains("Événement Apple          refusé : veille à la place (extinction forcée avec la règle sudoers)"))
    #expect(CLIRender.doctor(report(.wouldPrompt)).contains("pas encore accordé : demandé quand vous armez l'extinction"))
}

@Test func statusNamesIdleCommandsAndSuspendedSessions() {
    let snapshot = Snapshot(takenAt: referenceDate, sessions: [
        AgentSession(
            id: "d", pid: 1, name: "dev server", status: .idle, since: referenceDate - 60, cwd: "/w",
            backgroundShellCount: 2, idleShellCount: 1),
        AgentSession(id: "p", pid: 2, name: "paused", status: .busy, since: referenceDate - 30, cwd: "/w", suspended: true),
    ])
    let text = CLIRender.status(sampleReport(snapshot: snapshot))
    #expect(text.contains("dev server · 1 commande en arrière-plan · 1 commande inactive (ignorée pour la veille)"))
    #expect(text.contains("paused · suspendue"))
}

private func waitingOnlyReport(waitingFor seconds: TimeInterval, shutdown: ShutdownState) -> StatusReport {
    let snapshot = Snapshot(takenAt: referenceDate, sessions: [
        AgentSession(
            id: "w", pid: 3, name: "Gym tracker", status: .waiting, since: referenceDate - seconds, cwd: "/w",
            waitingFor: "input needed"),
    ])
    return sampleReport(snapshot: snapshot, policy: PolicyState(shutdown: shutdown))
}

@Test func statusExplainsTheWaitWhenAWaitingSessionAloneHoldsTheWork() throws {
    let report = waitingOnlyReport(waitingFor: 180, shutdown: .armed(grace: 120, workSeen: true, idleSince: nil))
    #expect(report.work.waitingHoldSeconds == 420)
    let text = CLIRender.status(report)
    #expect(text.contains("Travail      Personne au travail · 1 session en attente (encore 7 min)"))
    #expect(text.contains("Extinction   armé, attend la fin de l’attente (encore 7 min), puis extinction après 2 min"))
    #expect(report.shutdown?.state == "armed")

    let json = String(decoding: try ControlWire.encodeLine(report), as: UTF8.self)
    #expect(json.contains(#""waitingHoldSeconds":420"#))
}

@Test func statusKeepsItsStringsWhenNoWaitingSessionHoldsTheWork() throws {
    let report = waitingOnlyReport(waitingFor: 900, shutdown: .armed(grace: 120, workSeen: true, idleSince: referenceDate - 30))
    #expect(report.work.waitingHoldSeconds == nil)
    let text = CLIRender.status(report)
    #expect(text.contains("Travail      Personne au travail\n"))
    #expect(text.contains("Extinction   armé, extinction 2 min après le dernier agent"))
    let busy = CLIRender.status(sampleReport())
    #expect(busy.contains("12 agents au travail · 2 sessions"))
    let json = String(decoding: try ControlWire.encodeLine(report), as: UTF8.self)
    #expect(json.contains(#""waitingHoldSeconds":null"#))
}
