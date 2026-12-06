import LastTrackCore
import Foundation

/// Everything the CLI touches, injected so the whole command set runs in tests against a real
/// server on a temporary socket and a fake scanner.
public struct CLIEnvironment: Sendable {
    public var client: ControlClient
    /// Scans Claude Code's state without the app. The executable wires `SessionScanner` here;
    /// it is called again on every `wait` poll, so the scanner instance should be reused.
    public var localSnapshot: @Sendable () -> Snapshot
    /// Only `waitingPatience` matters offline.
    public var settings: @Sendable () -> Settings
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (TimeInterval) -> Void
    /// Starts the installed app; false when it is not installed or could not be opened.
    public var launchApp: @Sendable () -> Bool
    public var write: @Sendable (String) -> Void
    public var writeError: @Sendable (String) -> Void
    public var macOSVersion: String
    /// After launching the app: `launchAttempts` connection tries, `launchRetryInterval` apart.
    public var launchAttempts: Int
    public var launchRetryInterval: TimeInterval
    public var requestTimeout: TimeInterval
    /// `lasttrack --dry-run` (or `LASTTRACK_DRY_RUN=1`): `client` points at the dry-run socket,
    /// switching requests carry `requireDryRun`, and the installed app is never launched.
    public var dryRun: Bool
    /// The language of everything the CLI writes for a person (`Language.resolveForProcess()` in
    /// the executable). JSON output does not depend on it: `--json` asks the app for English.
    public var language: Language

    public init(
        client: ControlClient,
        localSnapshot: @escaping @Sendable () -> Snapshot,
        settings: @escaping @Sendable () -> Settings = { .defaults },
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        launchApp: @escaping @Sendable () -> Bool = { false },
        write: @escaping @Sendable (String) -> Void,
        writeError: @escaping @Sendable (String) -> Void,
        macOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        launchAttempts: Int = 60,
        launchRetryInterval: TimeInterval = 0.25,
        requestTimeout: TimeInterval = 5,
        dryRun: Bool = false,
        language: Language = .english
    ) {
        self.language = language
        self.client = client
        self.localSnapshot = localSnapshot
        self.settings = settings
        self.now = now
        self.sleep = sleep
        self.launchApp = launchApp
        self.write = write
        self.writeError = writeError
        self.macOSVersion = macOSVersion
        self.launchAttempts = launchAttempts
        self.launchRetryInterval = launchRetryInterval
        self.requestTimeout = requestTimeout
        self.dryRun = dryRun
    }

    /// Opens the app bundle from `~/Applications` (or `/Applications`) through LaunchServices,
    /// without stealing focus. No shell: absolute path and an argument array.
    public static func launchInstalledApp(paths: LastTrackPaths) -> Bool {
        let candidates = [
            paths.home.appending(path: "Applications/\(LastTrackVersion.appName).app", directoryHint: .isDirectory).path,
            "/Applications/\(LastTrackVersion.appName).app",
        ]
        guard let bundle = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return false }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-g", bundle]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}

/// The `lasttrack` command line, minus process plumbing: arguments in, text and an exit code out.
public enum CLI {
    /// Runs one command and returns the exit code (`CLIExitCode`).
    public static func run(arguments: [String], environment: CLIEnvironment) -> Int32 {
        Language.withLanguage(environment.language) { runInLanguage(arguments: arguments, environment: environment) }
    }

    /// "lasttrack: <message>\n" on standard error.
    static func errorLine(_ message: String) -> String {
        L10n.current.colon(LastTrackVersion.cliName) + message + "\n"
    }

    private static func runInLanguage(arguments: [String], environment: CLIEnvironment) -> Int32 {
        // `--dry-run` is global and may sit anywhere. The executable already picked the dry-run
        // socket from it; an environment that did not would send a dry-run command to the real app.
        let wantsDryRun = arguments.contains(DryRun.flag)
        if wantsDryRun, !environment.dryRun {
            environment.writeError(errorLine(L10n.current.dryRunFlagMismatch))
            return CLIExitCode.usage.rawValue
        }
        let command: CLICommand
        do {
            command = try CLIParser.parse(arguments.filter { $0 != DryRun.flag })
        } catch let error as CLIUsageError {
            environment.writeError(errorLine(error.message) + CLIRender.shortUsage)
            return CLIExitCode.usage.rawValue
        } catch {
            return CLIExitCode.usage.rawValue
        }
        return Runner(environment).run(command).rawValue
    }
}

private struct Runner {
    let env: CLIEnvironment

    init(_ environment: CLIEnvironment) { env = environment }

    private var t: any Localization { L10n.current }

    /// What the app writes its sentences in: English for JSON, which must not change with the
    /// language, the owner's language for text.
    private func replyLanguage(json: Bool) -> Language { json ? .english : env.language }

    private func error(_ message: String) { env.writeError(CLI.errorLine(message)) }

    func run(_ command: CLICommand) -> CLIExitCode {
        switch command {
        case .help:
            env.write(CLIRender.help)
            return .ok
        case .version:
            env.write("\(LastTrackVersion.cliName) \(LastTrackVersion.current)\n")
            return .ok
        case .status(let json): return status(json: json)
        case .agents(let json): return agents(json: json)
        case .awake(let on, let always, let json):
            let request = ControlRequest.setLidAwake(on: on, scope: on ? (always ? .always : .agents) : nil)
            return change(request, json: json, confirmation: CLIRender.lidAwakeConfirmation)
        case .awakeIdle(let on, let json):
            return change(.setKeepAwakeWhileWorking(on: on), json: json, confirmation: CLIRender.idleSleepConfirmation)
        case .shutdownArm(let grace, let action, let json):
            return change(
                .armShutdown(grace: grace, action: action), json: json, confirmation: CLIRender.shutdownConfirmation,
                requestedGrace: grace)
        case .shutdownDisarm(let json):
            return change(.disarmShutdown, json: json, confirmation: CLIRender.shutdownConfirmation)
        case .shutdownCancel(let json):
            return change(.cancelCountdown, json: json, confirmation: CLIRender.shutdownConfirmation)
        case .hold, .holdOff:
            // F2: the control lane sends `startManualHold` / `stopManualHold` (resolving a clock
            // time with `HoldRequest.span(now:)`) and prints the manual hold from the reply.
            error(t.notImplementedYet("hold"))
            return .appUnreachable
        case .configList, .configGet, .configSet:
            // F11: the control lane sends `config` / `setConfig`, falls back to the settings file
            // for list and get when the app does not answer, and prints `ConfigReport`.
            error(t.notImplementedYet("config"))
            return .appUnreachable
        case .wait(let timeout): return wait(timeout: timeout)
        case .doctor(let json): return doctor(json: json)
        }
    }

    // MARK: Read commands (work without the app)

    /// The app's report when it answers, else a local scan marked `notRunning`.
    private func report(json: Bool) -> StatusReport {
        do {
            let response = try env.client.send(.status, language: replyLanguage(json: json), timeout: env.requestTimeout)
            if response.ok, let status = response.status { return status }
            error(t.unexpectedReplyScanningLocally)
        } catch ControlClientError.appUnreachable {
            // The normal case when the app is not running: stay quiet.
        } catch {
            self.error(t.badReplyScanningLocally)
        }
        let now = env.now()
        return StatusReport(app: .notRunning, snapshot: env.localSnapshot(), now: now, settings: env.settings())
    }

    private func status(json: Bool) -> CLIExitCode {
        let report = report(json: json)
        return emit(json ? .json(report) : .text(CLIRender.status(report)))
    }

    private func agents(json: Bool) -> CLIExitCode {
        let report = report(json: json)
        return emit(json ? .json(AgentsReport(report)) : .text(CLIRender.agents(report)))
    }

    private func wait(timeout: TimeInterval?) -> CLIExitCode {
        let start = env.now()
        while true {
            if !workPresent() {
                env.write(t.waitDone + "\n")
                return .ok
            }
            let waited = env.now().timeIntervalSince(start)
            if let timeout, waited >= timeout {
                error(t.waitTimedOut)
                return .appUnreachable
            }
            let remaining = timeout.map { $0 - waited } ?? Tunables.tickInterval
            env.sleep(min(Tunables.tickInterval, max(0.05, remaining)))
        }
    }

    private func workPresent() -> Bool {
        if let response = try? env.client.send(.status, timeout: env.requestTimeout), response.ok, let status = response.status {
            return status.work.present
        }
        let snapshot = env.localSnapshot()
        return WorkRule.isWorkPresent(snapshot.summary, now: env.now(), waitingPatience: env.settings().waitingPatience)
    }

    // MARK: Commands that need the app

    /// `requestedGrace`: the `--grace` of `shutdown arm`. Arming an armed Mac keeps its grace, so a
    /// different one in the reply is said ("--grace N ignored"; `graceIgnored` in the JSON) and the
    /// exit code stays 0.
    private func change(
        _ request: ControlRequest, json: Bool, confirmation: (StatusReport) -> String, requestedGrace: TimeInterval? = nil
    ) -> CLIExitCode {
        switch sendStartingApp(env.dryRun ? request.requiringDryRun() : request, json: json) {
        case .success(let response):
            if let status = response.status, response.ok {
                if !env.dryRun, status.dryRun == true {
                    error(t.answeredByDryRun)
                }
                // The consent warning is for the owner: on stdout in human mode, on stderr with
                // --json so the JSON stays one parseable line.
                var text = confirmation(status)
                let graceNote = requestedGrace.flatMap { CLIRender.graceIgnoredNote(requested: $0, report: status) }
                if let graceNote {
                    if json { error(graceNote) }
                    text += graceNote + "\n"
                }
                // Reworded from the code in the owner's language (a JSON reply carries English).
                if let warning = response.automationConsent?.warning ?? response.warning {
                    if json { error(warning) }
                    text += t.warning(warning) + "\n"
                }
                if json, case .armShutdown = request {
                    return emit(.json(ArmReply(
                        status: status, graceIgnored: graceNote != nil, automationConsent: response.automationConsent
                    )))
                }
                return emit(json ? .json(status) : .text(text))
            }
            return refuse(response)
        case .failure(let failure) where failure.timedOut:
            return reportAfterTimeout(json: json, confirmation: confirmation)
        case .failure(let failure):
            env.writeError(failure.message)
            return .appUnreachable
        }
    }

    /// A switching request that timed out may still have been applied by the app's next tick, so
    /// the CLI never reports a plain failure: it reads the state once and prints it, or says it is
    /// unknown, and exits with `maybeApplied`.
    private func reportAfterTimeout(json: Bool, confirmation: (StatusReport) -> String) -> CLIExitCode {
        if let response = try? env.client.send(.status, language: replyLanguage(json: json), timeout: env.requestTimeout),
           response.ok, let status = response.status {
            error(t.timedOutCurrentState)
            _ = emit(json ? .json(status) : .text(confirmation(status)))
        } else {
            error(t.timedOutUnknownState)
        }
        return .maybeApplied
    }

    private func doctor(json: Bool) -> CLIExitCode {
        switch sendStartingApp(.doctor, json: json) {
        case .success(let response):
            if let doctor = response.doctor, response.ok {
                return emit(json ? .json(doctor) : .text(CLIRender.doctor(doctor)))
            }
            return refuse(response)
        case .failure(let failure):
            // Still say what the CLI knows on its own.
            if json {
                env.writeError(failure.message)
            } else {
                env.write(CLIRender.offlineDoctor(cliVersion: LastTrackVersion.current, macOSVersion: env.macOSVersion))
                env.writeError(failure.message)
            }
            return .appUnreachable
        }
    }

    private struct Unreachable: Error {
        var message: String
        /// The request was sent, or may have been, and no answer came in time.
        var timedOut = false
    }

    /// One try; if nobody listens, start the installed app and retry while it comes up. A dry run
    /// never starts the installed app: that would be the real one.
    private func sendStartingApp(_ request: ControlRequest, json: Bool) -> Result<ControlResponse, Unreachable> {
        let language = replyLanguage(json: json)
        do {
            return .success(try env.client.send(request, language: language, timeout: env.requestTimeout))
        } catch ControlClientError.appUnreachable {
            if env.dryRun { return .failure(Unreachable(message: CLI.errorLine(t.noDryRunInstance))) }
            guard env.launchApp() else {
                return .failure(Unreachable(message: CLI.errorLine(t.appNotInstalled)))
            }
            for _ in 0..<max(1, env.launchAttempts) {
                env.sleep(env.launchRetryInterval)
                do {
                    return .success(try env.client.send(request, language: language, timeout: env.requestTimeout))
                } catch ControlClientError.appUnreachable {
                    continue
                } catch {
                    return .failure(unreachable(error))
                }
            }
            return .failure(Unreachable(message: CLI.errorLine(t.appLaunchedNoAnswer)))
        } catch {
            return .failure(unreachable(error))
        }
    }

    private func unreachable(_ error: any Error) -> Unreachable {
        Unreachable(message: describe(error), timedOut: error as? ControlClientError == .timeout)
    }

    private func describe(_ error: any Error) -> String {
        let message = switch error as? ControlClientError {
        case .timeout: t.appTimedOut
        case .malformedResponse: t.appUnreadableReply
        default: t.appUnreachable
        }
        return CLI.errorLine(message)
    }

    private func refuse(_ response: ControlResponse) -> CLIExitCode {
        guard let failure = response.error else {
            error(t.appUnexpectedReply)
            return .appUnreachable
        }
        error(failure.message)
        return failure.code.exitCode
    }

    // MARK: Output

    private enum Output {
        case text(String)
        case json(any Encodable)
    }

    private func emit(_ output: Output) -> CLIExitCode {
        switch output {
        case .text(let text):
            env.write(text)
        case .json(let value):
            do {
                env.write(String(decoding: try ControlWire.encodeLine(value), as: UTF8.self))
            } catch {
                self.error(t.jsonWriteFailed)
                return .appUnreachable
            }
        }
        return .ok
    }
}

/// `lasttrack shutdown arm --json`: the resulting status, plus `graceIgnored`, true when the Mac
/// was already armed with another grace than the `--grace` given (the owner's grace is kept), and
/// `automationConsent` (`granted`, `requested`, `denied`, `unknown`) when the app reported it. The
/// consent sentence itself is not in the JSON: it goes to stderr, for people.
struct ArmReply: Encodable {
    var status: StatusReport
    var graceIgnored: Bool
    var automationConsent: AutomationConsent?

    private enum CodingKeys: String, CodingKey { case graceIgnored, automationConsent }

    func encode(to encoder: any Encoder) throws {
        try status.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(graceIgnored, forKey: .graceIgnored)
        try container.encodeIfPresent(automationConsent, forKey: .automationConsent)
    }
}

/// `lasttrack agents --json`: the working sessions and waiting sessions of a status report,
/// without the switches and power readings. Keys are always present.
///
/// ```
/// {"agentCount":11,"app":"running","generatedAt":"...","schema":1,"sessions":[...],"waiting":[...]}
/// ```
/// `sessions` and `waiting` have the same element shapes as in `StatusReport`.
public struct AgentsReport: Encodable, Equatable, Sendable {
    public var schema: Int
    public var app: AppPresence
    public var generatedAt: Date
    public var agentCount: Int
    public var sessions: [StatusReport.Session]
    public var waiting: [StatusReport.Waiting]

    public init(_ report: StatusReport) {
        schema = report.schema
        app = report.app
        generatedAt = report.generatedAt
        agentCount = report.work.agentCount
        sessions = report.sessions
        waiting = report.waiting
    }
}
