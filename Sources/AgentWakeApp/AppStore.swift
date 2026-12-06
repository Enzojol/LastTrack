import AgentWakeControl
import AgentWakeCore
import AgentWakePolicy
import AgentWakePower
import AgentWakeUI
import Foundation
import Observation

/// The app's single source of truth.
///
/// Every `Tunables.tickInterval` it scans and reads the power state off the main actor, steps the
/// policy, executes the effects in order and publishes `popover`. Ticks never overlap: a tick
/// requested while one runs (a switch moved, a control request) runs right after it, and the
/// commands queued meanwhile are all handed to that next step.
@MainActor
@Observable
final class AppStore {
    enum StartOutcome: Equatable {
        case started
        /// Another copy already answers on the control socket; this one must exit untouched.
        case anotherInstanceRunning
    }

    private(set) var popover: PopoverState
    private(set) var policy: PolicyState = .initial
    private(set) var settings: Settings
    private(set) var snapshot: Snapshot
    private(set) var readings: PowerReadings = .unknown
    private(set) var privilege: PrivilegeStatus = .unknown
    private(set) var launchAtLogin: Bool
    private(set) var installingPrivilege = false

    @ObservationIgnored let dependencies: AppDependencies
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let countdown: any CountdownPresenting
    @ObservationIgnored private let launchAgent: LaunchAgentFile
    @ObservationIgnored var onQuit: @MainActor () -> Void = {}

    @ObservationIgnored private var server: ControlServer?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private(set) var stopped = false
    @ObservationIgnored private var needsReconcile = true
    @ObservationIgnored private var hasTicked = false
    @ObservationIgnored private(set) var pendingCommands: [UserCommand] = []
    @ObservationIgnored private var tickRunning = false
    @ObservationIgnored private var tickRequested = false
    @ObservationIgnored private var tickWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var privilegeCheckedAt: Date?
    /// Set once a real (not dry-run) shutdown has been executed: nothing may be held after it.
    @ObservationIgnored private(set) var shutdownIssued = false
    @ObservationIgnored private var shutdownTask: Task<Void, Never>?
    @ObservationIgnored private var lastWorkPresent: Bool?
    @ObservationIgnored private var lastFailure: String?

    /// `sudo -n -l` is a process launch and leaves a line in the auth log, so it is not run every tick.
    static let privilegeRefreshInterval: TimeInterval = 60

    static let permissionMissingMessage =
        "La règle d’autorisation n’est pas installée : ouvrez AgentWake et touchez « autorisation requise »."

    static let dryRunRequiredMessage =
        "Cette commande vise une instance dry-run, mais cet AgentWake tourne en mode réel : rien n’a été changé."

    init(dependencies: AppDependencies, countdown: any CountdownPresenting) {
        self.dependencies = dependencies
        self.countdown = countdown
        defaults = dependencies.settingsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        launchAgent = LaunchAgentFile(paths: dependencies.paths)
        let now = dependencies.clock.now()
        let settings = Settings.load(from: defaults)
        self.settings = settings
        snapshot = .empty(at: now)
        launchAtLogin = launchAgent.isInstalled
        popover = PopoverState(
            snapshot: .empty(at: now), policy: .initial, settings: settings, power: .unknown, now: now,
            launchAtLogin: launchAgent.isInstalled, dryRun: dependencies.dryRun)
    }

    private var log: any EventLogging { dependencies.log }

    // MARK: Lifecycle

    /// Opens the control socket, then starts the tick loop. The first tick also runs the launch-time
    /// reset of a SleepDisabled left over by a previous run.
    func start() -> StartOutcome {
        guard !started else { return .started }
        let mode = dependencies.dryRun ? " (dry run)" : ""
        log.log("launch: AgentWake \(AgentWakeVersion.current)\(mode), pid \(getpid())")

        let server = ControlServer(socketPath: dependencies.paths.controlSocket) { [weak self] request in
            guard let self else { return .failure(.internalError, "AgentWake est en train de quitter.") }
            return await self.handle(request)
        }
        do {
            try server.start()
            self.server = server
        } catch ControlServerError.alreadyRunning {
            log.log("launch: another AgentWake already answers on the control socket, exiting")
            return .anotherInstanceRunning
        } catch {
            log.log("launch: control socket unavailable: \(error)")
        }

        started = true
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.kick()
                try? await Task.sleep(for: .seconds(Tunables.tickInterval))
            }
        }
        return .started
    }

    /// Quit and SIGTERM: stop ticking, close the socket, give back whatever is held.
    func stop() {
        guard started, !stopped else { return }
        stopped = true
        timerTask?.cancel()
        server?.stop()
        server = nil
        countdown.hide()
        let flag = dependencies.paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)
        if policy.sleepDisabledRequested || FileManager.default.fileExists(atPath: flag) {
            do {
                let write = try dependencies.power.setSleepDisabled(false)
                if write.isMismatch { log.log("quit: SleepDisabled still reads 1 after the reset") }
            } catch {
                log.log("quit: SleepDisabled reset failed: \(error)")
            }
        }
        if policy.idleAssertionHeld {
            try? dependencies.power.setIdleAssertion(false)
        }
        log.log("quit: AgentWake stopped")
    }

    // MARK: Ticks

    /// Asks for a tick; returns at once.
    func kick() {
        guard !stopped else { return }
        tickRequested = true
        guard !tickRunning else { return }
        tickRunning = true
        Task { await runTicks() }
    }

    /// Returns once a tick that started after this call has finished.
    func tickNow() async {
        guard !stopped else { return }
        await withCheckedContinuation { continuation in
            tickWaiters.append(continuation)
            kick()
        }
    }

    private func runTicks() async {
        while tickRequested, !stopped {
            tickRequested = false
            let waiters = tickWaiters
            tickWaiters = []
            await tickBody()
            waiters.forEach { $0.resume() }
        }
        tickRunning = false
        // A stop during a tick leaves waiters behind; release them so no request hangs.
        let leftovers = tickWaiters
        tickWaiters = []
        leftovers.forEach { $0.resume() }
    }

    private struct Gathered: Sendable {
        var snapshot: Snapshot
        var readings: PowerReadings
        var privilege: PrivilegeStatus?
    }

    private func tickBody() async {
        let deps = dependencies
        let reconcile = needsReconcile
        needsReconcile = false
        let refreshPrivilege = privilegeCheckedAt.map {
            deps.clock.now().timeIntervalSince($0) >= Self.privilegeRefreshInterval
        } ?? true

        let gathered = await Task.detached {
            if reconcile {
                do {
                    try deps.power.reconcileAtLaunch(wantSleepDisabled: false)
                } catch {
                    deps.log.log("launch: SleepDisabled reconcile failed: \(error)")
                }
            }
            return Gathered(
                snapshot: deps.scan(), readings: deps.power.readings(),
                privilege: refreshPrivilege ? deps.power.privilegeStatus() : nil)
        }.value
        guard !stopped else { return }

        let now = deps.clock.now()
        if let fresh = gathered.privilege { updatePrivilege(fresh, at: now) }
        snapshot = gathered.snapshot
        readings = gathered.readings

        let commands = pendingCommands
        pendingCommands = []
        let input = PolicyInput(
            now: now, work: snapshot.summary, power: readings, settings: settings, privilege: privilege,
            commands: commands)
        let step = Policy.step(policy, input, shutdownIssued: shutdownIssued)
        policy = step.state
        logWorkChange(now: now)

        for effect in step.effects {
            guard !stopped else { return }
            await execute(effect)
        }
        syncCountdown()
        publish(now: now)
        hasTicked = true
    }

    private func execute(_ effect: PolicyEffect) async {
        let deps = dependencies
        switch effect {
        case .setSleepDisabled(let on):
            let result = await Task.detached { Result { try deps.power.setSleepDisabled(on) } }.value
            switch result {
            case .success(let write):
                lastFailure = nil
                // The readings were taken before the write; answer with what it read back.
                readings.sleepDisabled = write.actual
                if write.isMismatch {
                    log.log("SleepDisabled mismatch: asked \(on ? 1 : 0), reads \(write.actual ? 1 : 0)")
                }
            case .failure(let error):
                // Roll the request back so the next tick retries; a missing rule turns into
                // `needsPermission` instead, which stops the retries.
                policy.sleepDisabledRequested = !on
                if error as? PowerControlError == .permissionMissing {
                    updatePrivilege(.missing, at: deps.clock.now())
                }
                logFailure("SleepDisabled \(on ? 1 : 0) failed: \(error)")
            }

        case .holdIdleAssertion(let held):
            let result = await Task.detached { Result { try deps.power.setIdleAssertion(held) } }.value
            if case .failure(let error) = result {
                policy.idleAssertionHeld = !held
                logFailure("idle assertion \(held ? "hold" : "release") failed: \(error)")
            }

        case .shutdown:
            countdown.hide()
            if !deps.dryRun { shutdownIssued = true }
            log.log(deps.dryRun ? "shutdown: running the tiers in dry run" : "shutdown: running the tiers")
            shutdownTask = Task.detached {
                let results = await deps.shutdown.execute()
                let summary = results.map { "\($0.tier.rawValue)=\($0.outcome)" }.joined(separator: ", ")
                deps.log.log("shutdown: tiers done: \(summary)")
            }

        case .saveSettings(let new):
            settings = new
            new.save(to: defaults)

        case .countdownStarted, .countdownStopped:
            // The panel follows the policy state after the effects; see `syncCountdown`.
            break

        case .log(let line):
            log.log(line)
        }
    }

    private func logFailure(_ line: String) {
        guard line != lastFailure else { return }
        lastFailure = line
        log.log(line)
    }

    private func updatePrivilege(_ fresh: PrivilegeStatus, at now: Date) {
        if fresh != privilege { log.log("privilege: \(privilege.rawValue) -> \(fresh.rawValue)") }
        privilege = fresh
        privilegeCheckedAt = now
    }

    private func logWorkChange(now: Date) {
        let present = WorkRule.isWorkPresent(snapshot.summary, now: now, waitingPatience: settings.waitingPatience)
        guard present != lastWorkPresent else { return }
        lastWorkPresent = present
        log.log(present
            ? "work: present, \(snapshot.agentCount) agents, \(snapshot.waitingSessions.count) waiting"
            : "work: none")
    }

    private func syncCountdown() {
        if case .countdown(_, let endsAt) = policy.shutdown {
            countdown.show(endsAt: endsAt) { [weak self] in self?.perform(.cancelCountdown) }
        } else if countdown.isVisible {
            countdown.hide()
        }
    }

    private func publish(now: Date) {
        popover = PopoverState(
            snapshot: snapshot, policy: policy, settings: settings, power: readings, now: now,
            launchAtLogin: launchAtLogin, dryRun: dependencies.dryRun)
    }

    // MARK: Commands

    /// From the popover: queue the command and tick at once so the switch answers immediately.
    func perform(_ command: UserCommand) {
        pendingCommands.append(command)
        kick()
    }

    /// The control socket handler runs on the cooperative pool; the work happens on the main actor.
    nonisolated func handle(_ request: ControlRequest) async -> ControlResponse {
        await respond(to: request)
    }

    func respond(to request: ControlRequest) async -> ControlResponse {
        guard !stopped else { return .failure(.refused, "AgentWake est en train de quitter.") }
        switch request {
        case .status:
            if !hasTicked { await tickNow() }
            return .success(statusReport())
        case .doctor:
            return .success(await doctorReport())
        case .requiringDryRun(let inner):
            // Sent by `agentwake --dry-run`: refused before anything is queued unless this is one.
            guard dependencies.dryRun else {
                log.log("control: refused a request meant for a dry run (\(inner.unwrapped))")
                return .failure(.refused, Self.dryRunRequiredMessage)
            }
            return await respond(to: inner.unwrapped)
        case .setLidAwake, .armShutdown, .disarmShutdown, .cancelCountdown:
            if case .setLidAwake(true, _) = request {
                if privilege != .installed { await refreshPrivilege() }
                guard privilege == .installed else {
                    log.log("control: lid-awake refused, privilege \(privilege.rawValue)")
                    return .failure(.permissionMissing, Self.permissionMissingMessage)
                }
            }
            guard let command = request.userCommand else {
                return .failure(.badRequest, "Requête inconnue.")
            }
            pendingCommands.append(command)
            await tickNow()
            return .success(statusReport())
        }
    }

    func statusReport() -> StatusReport {
        StatusReport(
            app: .running, snapshot: snapshot, now: dependencies.clock.now(), settings: settings,
            policy: policy, power: readings, dryRun: dependencies.dryRun)
    }

    private func refreshPrivilege() async {
        let power = dependencies.power
        let fresh = await Task.detached { power.privilegeStatus() }.value
        updatePrivilege(fresh, at: dependencies.clock.now())
    }

    func doctorReport() async -> DoctorReport {
        let deps = dependencies
        let probed = await Task.detached {
            (
                privilege: deps.power.privilegeStatus(),
                appleEvent: deps.shutdown.appleEventPermission(),
                claude: ClaudeVersion.newest(in: deps.paths.claudeSessions),
                owns: FileManager.default.fileExists(atPath: deps.paths.sleepDisabledOwnershipFlag.path(percentEncoded: false))
            )
        }.value
        updatePrivilege(probed.privilege, at: deps.clock.now())

        var notes: [String] = []
        if deps.dryRun {
            notes.append("Mode simulation : aucune action système n’est exécutée, tout est écrit dans le journal.")
            notes.append("La règle sudo n’est pas vérifiée en simulation (elle est supposée installée).")
        }
        if probed.privilege == .missing {
            notes.append("Règle sudo absente : « Rester éveillé capot fermé » et l’extinction forcée ne fonctionneront pas. Touchez « autorisation requise » dans AgentWake.")
        }
        switch probed.appleEvent {
        case .wouldPrompt: notes.append("L’extinction propre demandera une autorisation d’automatisation la première fois.")
        case .denied: notes.append("Automatisation de loginwindow refusée : l’extinction passera par sudo ou la mise en veille.")
        default: break
        }
        let running = Bundle.main.bundleURL.standardizedFileURL.path(percentEncoded: false)
        let installed = InstalledApp.bundle(home: deps.paths.home).standardizedFileURL.path(percentEncoded: false)
        if running.trimmingCharacters(in: ["/"]) != installed.trimmingCharacters(in: ["/"]) {
            notes.append("Cette copie ne tourne pas depuis ~/Applications/AgentWake.app.")
        }

        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DoctorReport(
            // A dry run assumes the rule rather than running sudo, so it cannot vouch for it.
            privilegeRule: deps.dryRun ? .unknown : probed.privilege, appleEventPermission: probed.appleEvent,
            loginItem: launchAtLogin ? .enabled : .disabled,
            appVersion: AgentWakeVersion.current, cliVersion: AgentWakeVersion.current,
            macOSVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            claudeVersion: probed.claude, dryRun: deps.dryRun, ownsSleepDisabled: probed.owns, notes: notes)
    }

    // MARK: Popover actions

    func setLaunchAtLogin(_ on: Bool) {
        guard on != launchAtLogin else { return }
        if dependencies.writesLaunchAgent {
            do {
                try on ? launchAgent.install() : launchAgent.remove()
                log.log("login item: LaunchAgent \(on ? "written" : "removed")")
            } catch {
                log.log("login item: LaunchAgent \(on ? "write" : "removal") failed: \(error)")
            }
            launchAtLogin = launchAgent.isInstalled
        } else {
            log.log("dry-run: \(on ? "write" : "remove") \(launchAgent.url.path(percentEncoded: false))")
            launchAtLogin = on
        }
        publish(now: dependencies.clock.now())
    }

    /// Runs the single administrator prompt off the main actor; it blocks while the dialog is open.
    func installPrivilege() {
        guard !installingPrivilege else { return }
        installingPrivilege = true
        let deps = dependencies
        Task {
            let result = await Task.detached { Result { try deps.power.installPrivilegeRule() } }.value
            installingPrivilege = false
            switch result {
            case .success: break
            case .failure(let error as PowerControlError) where error == .userCancelled: break
            case .failure(let error): log.log("privilege: install failed: \(error)")
            }
            await refreshPrivilege()
            kick()
        }
    }

    var actions: PopoverActions {
        PopoverActions(
            setShutdownArmed: { [weak self] armed in self?.perform(armed ? .armShutdown(grace: nil) : .disarmShutdown) },
            setLidAwake: { [weak self] on in self?.perform(.setLidAwake(on: on, scope: nil)) },
            requestPermission: { [weak self] in self?.installPrivilege() },
            cancelCountdown: { [weak self] in self?.perform(.cancelCountdown) },
            setLaunchAtLogin: { [weak self] on in self?.setLaunchAtLogin(on) },
            quit: { [weak self] in self?.onQuit() })
    }
}

/// Claude Code version, from the newest session file. Only `*.json` is opened: the `.key`
/// files next to them are never read.
enum ClaudeVersion {
    static func newest(in sessions: URL) -> String? {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: sessions, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        else { return nil }
        let newest = entries
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> (URL, Date)? in
                guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                else { return nil }
                return (url, date)
            }
            .max { $0.1 < $1.1 }?.0
        guard let newest, let data = try? Data(contentsOf: newest),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["version"] as? String
    }
}
