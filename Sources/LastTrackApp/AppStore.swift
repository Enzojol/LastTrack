import LastTrackControl
import LastTrackCore
import LastTrackPolicy
import LastTrackPower
import LastTrackUI
import Foundation
import Observation

/// The app's single source of truth.
///
/// Every `Tunables.tickInterval` it scans and reads the power state off the main actor, steps the
/// policy, executes the effects in order and publishes `popover`. Ticks never overlap: a tick
/// requested while one runs (a switch moved, a control request) runs right after it, and the
/// commands queued meanwhile are all handed to that next step. A switching control request is
/// answered by the tick that applied its command, whichever that is. A scan that does not answer
/// within `scanDeadline` leaves the tick blind rather than stuck (`scanWithDeadline`).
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
    /// Apple-event permission of the graceful shutdown, probed without prompting on the privilege
    /// refresh and after a consent request.
    private(set) var automationPermission: AppleEventPermission = .unknown
    private(set) var launchAtLogin: Bool
    private(set) var installingPrivilege = false
    /// Why the last install of the permission failed; nil after a success, a cancel, or while an
    /// attempt runs.
    private(set) var privilegeInstallProblem: PrivilegeInstallProblem?
    /// The sudoers rule of an earlier version, which also granted `/sbin/shutdown -h now`, is still
    /// in place. Probed at the first tick, after every administrator prompt and by doctor: only a
    /// prompt can change it, and each `sudo -n -l` leaves a line in the auth log.
    private(set) var olderRuleGrantsShutdown = false

    @ObservationIgnored let dependencies: AppDependencies
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let countdown: any CountdownPresenting
    @ObservationIgnored private let launchAgent: LaunchAgentFile
    @ObservationIgnored var onQuit: @MainActor () -> Void = {}
    /// "Settings…" in the panel menu, and "Turn On" in the notification hint.
    @ObservationIgnored var onOpenSettings: @MainActor () -> Void = {}
    /// "Until a Time…" in the panel menu's "Keep Awake".
    @ObservationIgnored var onChooseClockTime: @MainActor () -> Void = {}
    /// A click on a notification.
    @ObservationIgnored var onOpenPanel: @MainActor () -> Void = {}
    /// What macOS says about notifications, read without asking (and once asked, from the Settings
    /// click only). A refusal seen in this run is kept even if a later read says "not asked".
    private(set) var notificationAuthorization: NotificationAuthorization = .notDetermined
    @ObservationIgnored private var notificationRefusedThisRun = false
    /// Bumped when the interface language changes, so the windows redraw their words.
    private(set) var languageRevision = 0
    /// "Not Now" in the notification hint: applied to the settings at the start of the next tick,
    /// so a tick in progress cannot save over it.
    @ObservationIgnored private(set) var hintDismissPending = false

    @ObservationIgnored private var server: ControlServer?
    /// Set when the control socket could not be opened for another reason than a running
    /// instance; the app keeps running and the popover says so.
    private(set) var controlSocketUnavailable = false
    /// "Open at Login" was refused for this copy, until the switch is tried again.
    private(set) var loginItemRefused = false
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    /// Keeps App Nap from stretching the 2 s ticks, so the countdown and the switches answer on
    /// time. `userInitiatedAllowingIdleSystemSleep` leaves idle sleep alone.
    @ObservationIgnored private var watchActivity: (any NSObjectProtocol)?
    @ObservationIgnored private var started = false
    @ObservationIgnored private(set) var stopped = false
    @ObservationIgnored private var needsReconcile = true
    @ObservationIgnored private var hasTicked = false
    /// `clock.asleepTotal()` at the previous tick: its growth is the time the Mac really slept,
    /// which a slow tick never adds to.
    @ObservationIgnored private var lastAsleepTotal: TimeInterval?
    @ObservationIgnored private(set) var pendingCommands: [UserCommand] = []
    @ObservationIgnored private var tickRunning = false
    @ObservationIgnored private var tickRequested = false
    @ObservationIgnored private var tickWaiters: [CheckedContinuation<Void, Never>] = []
    /// Control requests waiting for the tick that applies their command: resumed by the tick that
    /// read `pendingCommands` after appending them, once its effects have run.
    @ObservationIgnored private var commandWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var privilegeCheckedAt: Date?
    /// True while the Automation consent dialog is open (its call has not returned).
    @ObservationIgnored private(set) var consentRequestInFlight = false
    /// Set once a real (not dry-run) shutdown has been executed: nothing may be held after it.
    /// Cleared by `cancelPendingShutdown`, by a wake, or once the pending state expires.
    @ObservationIgnored private(set) var shutdownIssued = false
    @ObservationIgnored private var shutdownTask: Task<Void, Never>?
    /// Read by the executor between tiers; set by `cancelPendingShutdown`. Cancelling
    /// `shutdownTask` alone does not reach the detached task the tiers run on.
    @ObservationIgnored private var shutdownCancellation: ShutdownCancellation?
    /// A fired shutdown whose follow-up helper may still put the Mac to sleep; mirrored in the
    /// marker file. Set at fire time, or adopted at launch from a fresh marker.
    private(set) var pendingShutdown: ShutdownPending?
    @ObservationIgnored private var lastWorkPresent: Bool?
    /// The `LidHoldRecord` last written (or restored), nil when none is on disk.
    @ObservationIgnored private var lidHoldRecorded: LidHoldRecord?
    @ObservationIgnored private let bootTime: Date?
    @ObservationIgnored private var lastScanHealth: String?
    @ObservationIgnored private var lastFailure: String?

    /// A SleepDisabled write that failed (or a release that did not take while ours), retried
    /// with a capped exponential backoff instead of on every tick.
    struct WriteRetry: Equatable {
        /// The value that could not be written.
        var value: Bool
        var failures: Int
        var lastFailureAt: Date
    }
    @ObservationIgnored private(set) var writeRetry: WriteRetry?
    /// A release refused by sudo (rule missing) at this time. Tried again only once the privilege
    /// refresh reports `.installed`, or once per `privilegeRefreshInterval`; never by a prompt.
    @ObservationIgnored private(set) var releaseBlockedAt: Date?
    /// The privilege went back to `.installed` since the last tick.
    @ObservationIgnored private var privilegeRestored = false
    /// An ownership flag existed at the last tick.
    @ObservationIgnored private var ownsSleepDisabled = false
    private(set) var resettingSleep = false
    /// For the status: why SleepDisabled is not what the switch asks; nil when it is.
    @ObservationIgnored private(set) var sleepDisabledProblem: SleepDisabledProblem?
    /// How long a tick waits for the scan before it steps the policy blind.
    @ObservationIgnored var scanDeadline: TimeInterval = AppStore.scanDeadline
    /// A scan that missed its deadline. Until it returns no other scan starts and every tick steps
    /// the policy blind; the first tick after it returns uses its answer.
    @ObservationIgnored private var lateScan: ScanRun?
    /// When a scan last answered (in time, or late and used), for `blindScanMemory`.
    @ObservationIgnored private var lastAnsweredScanAt: Date?

    /// 2, 4, 8 ... seconds after the last failure, at most 60.
    static func retryDelay(afterFailures failures: Int) -> TimeInterval {
        min(60, pow(2, Double(max(1, failures))))
    }

    /// `sudo -n -l` is a process launch and leaves a line in the auth log, so it is not run every tick.
    static let privilegeRefreshInterval: TimeInterval = 60

    /// A scan takes well under a tick. Past five ticks it is taken as stuck, so the guards of a
    /// lid-closed hold keep running on fresh power readings.
    static let scanDeadline: TimeInterval = 5 * Tunables.tickInterval

    /// A blind tick keeps the sessions of the last scan that answered for at most this long after
    /// it, so a stuck scan does not drop the holds under a working agent, nor keep them for good.
    static let blindScanMemory: TimeInterval = 10 * 60

    static var permissionMissingMessage: String { L10n.current.permissionMissingReply }

    static var dryRunRequiredMessage: String { L10n.current.dryRunRequiredReply }

    init(dependencies: AppDependencies, countdown: any CountdownPresenting) {
        self.dependencies = dependencies
        self.countdown = countdown
        defaults = dependencies.settingsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        launchAgent = LaunchAgentFile(paths: dependencies.paths, program: dependencies.runningExecutable)
        bootTime = dependencies.bootTime()
        let now = dependencies.clock.now()
        let settings = Settings.load(from: defaults)
        self.settings = settings
        snapshot = .empty(at: now)
        launchAtLogin = launchAgent.isInstalled
        popover = PopoverState(
            snapshot: .empty(at: now), policy: .initial, settings: settings, power: .unknown, now: now,
            launchAtLogin: launchAgent.isInstalled, dryRun: dependencies.dryRun)
        adoptPendingShutdown(now: now)
        restoreLidHold()
    }

    private var log: any EventLogging { dependencies.log }

    /// True while the App Nap opt-out is held (from `start()` to `stop()`).
    var holdsWatchActivity: Bool { watchActivity != nil }

    // MARK: Lifecycle

    /// Takes the instance lock and opens the control socket, then starts the tick loop. Another
    /// instance holding the lock makes this one exit untouched; any other socket error is logged
    /// and shown in the popover, and the app runs on without the socket. The first tick also runs
    /// the launch-time reset of a SleepDisabled left over by a previous run.
    func start() -> StartOutcome {
        guard !started else { return .started }
        let mode = dependencies.dryRun ? " (dry run)" : ""
        log.log("launch: Last Track \(LastTrackVersion.current)\(mode), pid \(getpid())")

        let server = ControlServer(
            socketPath: dependencies.paths.controlSocket, lockPath: dependencies.paths.controlLock
        ) { [weak self] request, language in
            guard let self else { return .failure(.internalError, language.strings.appQuitting) }
            return await self.handle(request, language: language)
        }
        do {
            try server.start()
            self.server = server
        } catch ControlServerError.alreadyRunning {
            log.log("launch: another Last Track holds the instance lock or answers on the control socket, exiting")
            return .anotherInstanceRunning
        } catch {
            log.log("launch: control socket unavailable: \(error)")
            // Kept so the lock stays held for the process lifetime: a second copy still exits.
            self.server = server
            controlSocketUnavailable = true
            popover.controlSocketUnavailable = true
        }

        started = true
        dependencies.notifier.setClickHandler { [weak self] in self?.onOpenPanel() }
        Task { await refreshNotificationAuthorization() }
        watchActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep], reason: "Last Track watch")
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
        if let watchActivity { ProcessInfo.processInfo.endActivity(watchActivity) }
        watchActivity = nil
        server?.stop()
        server = nil
        releaseCommandWaiters()
        countdown.hide()
        // Unconditional: it latches the controller so an acquire still in flight on a detached
        // task is refused or undone, and it is a no-op when nothing is owned. It blocks the main
        // thread until such an acquire ends, which the command deadlines bound.
        do {
            try dependencies.power.releaseForQuit()
        } catch {
            log.log("quit: SleepDisabled reset failed: \(error)")
        }
        if policy.idleAssertionHeld {
            try? dependencies.power.setIdleAssertion(false)
        }
        // A clean quit ends the hold, so the next launch starts a new count.
        try? FileManager.default.removeItem(at: dependencies.paths.lidHoldRecord)
        log.log("quit: Last Track stopped")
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
        if stopped { releaseCommandWaiters() }
    }

    private func releaseCommandWaiters() {
        let leftovers = commandWaiters
        commandWaiters = []
        leftovers.forEach { $0.resume() }
    }

    /// Claude Code's own scan, then every other provider merged in (`AgentScanComposer`), given the
    /// scan's own time so the providers reuse its process table.
    nonisolated static func composedScan(_ deps: AppDependencies, settings: ScanSettings) -> Snapshot {
        let primary = deps.scan()
        guard !deps.agentProviders.isEmpty else { return primary }
        return AgentScanComposer.compose(primary, providers: deps.agentProviders, settings: settings, now: primary.takenAt)
    }

    private struct Gathered: Sendable {
        var readings: PowerReadings
        var privilege: PrivilegeStatus?
        var olderRule: Bool?
        var automationPermission: AppleEventPermission?
        var ownsSleepDisabled: Bool
    }

    private func tickBody() async {
        let deps = dependencies
        let reconcile = needsReconcile
        needsReconcile = false
        let refreshPrivilege = privilegeCheckedAt.map {
            deps.clock.now().timeIntervalSince($0) >= Self.privilegeRefreshInterval
        } ?? true
        let probeOlderRule = privilegeCheckedAt == nil
        // While a shutdown is armed or counting down, the words of the alert and of every reply
        // follow the Automation permission, and the shutdown reads it again when it fires: so it is
        // read on every tick (a cheap call that never prompts), not once a minute.
        let readAutomation = refreshPrivilege || shutdownWordingFollowsPermission

        // The power side runs beside the scan, so a scan that never returns cannot hold back the
        // readings the guards need.
        let power = Task.detached {
            if reconcile {
                do {
                    try deps.power.reconcileAtLaunch(wantSleepDisabled: false)
                } catch PowerControlError.permissionMissing {
                    deps.log.log("launch: SleepDisabled left at 1 by a previous run cannot be reset, the sudoers rule is missing: the Mac cannot sleep until the owner resets it from the popover")
                } catch {
                    deps.log.log("launch: SleepDisabled reconcile failed: \(error)")
                }
            }
            let owns = !deps.paths.existingOwnershipFlags().isEmpty
            // Tells the watchdog this app still ticks; it releases the hold when this stops.
            if owns { WatchdogHeartbeat.touch(deps.paths.sleepDisabledHeartbeat) }
            return Gathered(
                readings: deps.power.readings(),
                privilege: refreshPrivilege ? deps.power.privilegeStatus() : nil,
                olderRule: probeOlderRule ? deps.power.olderRuleGrantsShutdown() : nil,
                automationPermission: readAutomation ? deps.shutdown.appleEventPermission() : nil,
                ownsSleepDisabled: owns)
        }
        // Read on the main actor, so a setting changed by the window or the CLI steers this very tick.
        let scanned = await scanWithDeadline(settings: settings.scanSettings)
        let gathered = await power.value
        guard !stopped else { return }

        let now = deps.clock.now()
        let asleepTotal = deps.clock.asleepTotal()
        let sleptFor = lastAsleepTotal.map { max(0, asleepTotal - $0) } ?? 0
        lastAsleepTotal = asleepTotal
        if let fresh = gathered.privilege { updatePrivilege(fresh, at: now) }
        if let fresh = gathered.olderRule { updateOlderRule(fresh) }
        if let fresh = gathered.automationPermission { updateAutomationPermission(fresh) }
        if let scanned {
            snapshot = scanned
            lastAnsweredScanAt = now
        } else {
            snapshot = blindSnapshot(at: now)
        }
        readings = gathered.readings
        let ownedBefore = ownsSleepDisabled
        ownsSleepDisabled = gathered.ownsSleepDisabled
        reassertIfTheFlagWentAway(ownedBefore: ownedBefore)

        reviewPendingShutdown(
            now: now,
            workPresent: WorkRule.isWorkPresent(snapshot.summary, now: now, waitingPatience: settings.waitingPatience))

        armDueRetry(now: now)

        if hintDismissPending {
            hintDismissPending = false
            settings.notificationHintDismissed = true
            settings.save(to: defaults)
            log.log("notifications: hint dismissed")
        }

        let commands = pendingCommands
        pendingCommands = []
        // The requests whose commands this step applies are answered once it is done.
        let answered = commandWaiters
        commandWaiters = []
        defer { answered.forEach { $0.resume() } }
        let input = PolicyInput(
            now: now, work: snapshot.summary, power: readings, settings: settings, privilege: privilege,
            commands: commands, ownsSleepDisabled: gathered.ownsSleepDisabled, sleptFor: sleptFor)
        let step = Policy.step(policy, input, shutdownIssued: shutdownIssued)
        policy = step.state
        recordLidHold(now: now)
        logWorkChange(now: now)
        logScanHealth()

        for effect in step.effects {
            guard !stopped else { return }
            await execute(effect)
        }
        syncCountdown()
        publish(now: now)
        hasTicked = true
    }

    /// Claude Code's scan and the providers, given `scanDeadline` to answer; nil when they did not.
    /// A scan past its deadline is left to finish. Until it returns no other scan starts, so a
    /// stuck scan never piles up more of itself; once it has, its answer stands for the next tick,
    /// so a scan that is always a little slower than the deadline still feeds the policy.
    private func scanWithDeadline(settings: ScanSettings) async -> Snapshot? {
        if let late = lateScan {
            guard let answer = late.answer else { return nil }
            lateScan = nil
            log.log("scan: the late scan returned, its answer used")
            return answer
        }
        let deps = dependencies
        let run = ScanRun()
        if let snapshot = await run.result(within: scanDeadline, scan: { Self.composedScan(deps, settings: settings) }) {
            return snapshot
        }
        lateScan = run
        log.log("scan: no answer within \(Int(scanDeadline)) s, the policy steps without it until it returns")
        return nil
    }

    /// The scan did not answer: a failed scan, which holds the end action off. The sessions of the
    /// last scan that answered are kept for `blindScanMemory`, so the holds follow the last known
    /// picture instead of letting the Mac sleep under a working agent; past it nothing is kept and
    /// nothing is held for them. The guards run on fresh readings as on any tick.
    private func blindSnapshot(at now: Date) -> Snapshot {
        let remembers = lastAnsweredScanAt.map { now.timeIntervalSince($0) < Self.blindScanMemory } ?? false
        var blind = Snapshot(
            takenAt: now, sessions: remembers ? snapshot.sessions : [],
            unrecognizedSessionCount: remembers ? snapshot.unrecognizedSessionCount : 0,
            scanFailed: true, claudeRoots: snapshot.claudeRoots)
        blind.skippedClaudeRoots = snapshot.skippedClaudeRoots
        blind.skippedCodexRoots = snapshot.skippedCodexRoots
        return blind
    }

    /// True while a scan that missed its deadline has not returned.
    var scanIsLate: Bool { lateScan.map { !$0.hasReturned } ?? false }

    /// Our flag went away while the policy believes it holds: the watchdog released the hold of an
    /// app it took for frozen, or the flag was removed by hand. The policy is made to believe the
    /// hold was never written, so it asks again if it still wants it; the controller then reads
    /// SleepDisabled back and never takes over a 1 it did not set.
    private func reassertIfTheFlagWentAway(ownedBefore: Bool) {
        guard ownedBefore, !ownsSleepDisabled, policy.sleepDisabledRequested,
              writeRetry == nil, releaseBlockedAt == nil
        else { return }
        policy.sleepDisabledRequested = false
        log.log("lid-awake: the ownership flag is gone while holding, asking the controller again")
    }

    func execute(_ effect: PolicyEffect) async {
        let deps = dependencies
        switch effect {
        case .setSleepDisabled(let on):
            let result = await Task.detached { Result { try deps.power.setSleepDisabled(on) } }.value
            let now = deps.clock.now()
            // The write may have created or removed our flag: a flag that disappears before the
            // next tick must still be seen as gone (`reassertIfTheFlagWentAway`).
            ownsSleepDisabled = !deps.paths.existingOwnershipFlags().isEmpty
            switch result {
            case .success(let write):
                // The readings were taken before the write; answer with what it read back.
                readings.sleepDisabled = write.actual
                if write.isMismatch, !on, ownsSleepDisabled {
                    // A release that did not take while the 1 is still ours: release again later.
                    noteWriteFailure(value: false, at: now)
                    sleepDisabledProblem = .releaseDidNotTake(retryIn: Int(Self.retryDelay(afterFailures: writeRetry?.failures ?? 1)))
                    logFailure("SleepDisabled release did not take (reads 1, still ours), retrying")
                } else {
                    // A mismatch without our flag (not ours), or an acquire that reads 0: never
                    // fight a value Last Track does not own, and never loop on `disablesleep 1`.
                    if write.isMismatch {
                        logFailure("SleepDisabled mismatch: asked \(on ? 1 : 0), reads \(write.actual ? 1 : 0)")
                    } else {
                        lastFailure = nil
                    }
                    writeRetry = nil
                    sleepDisabledProblem = nil
                    releaseBlockedAt = nil
                }
            case .failure(let error):
                if error as? PowerControlError == .permissionMissing {
                    // Nothing was written. A refused acquire leaves 0, and `needsPermission` stops
                    // the policy from asking again. A refused release leaves our 1: the policy is
                    // told it was released so it does not re-emit on every tick, and
                    // `armDueRetry` tries again at most once per privilege refresh.
                    policy.sleepDisabledRequested = false
                    if !on { releaseBlockedAt = now }
                    updatePrivilege(.missing, at: now)
                } else {
                    // The policy keeps the value it asked for; `armDueRetry` hands the effect back
                    // to it once the backoff has passed, so it is not re-emitted on every tick.
                    noteWriteFailure(value: on, at: now)
                    sleepDisabledProblem = .commandFailed(retryIn: Int(Self.retryDelay(afterFailures: writeRetry?.failures ?? 1)))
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
            fireShutdown()

        case .saveSettings(let new):
            if new != settings, var retry = writeRetry {
                // The owner changed something: the next tick tries again at once.
                retry.failures = 0
                retry.lastFailureAt = .distantPast
                writeRetry = retry
            }
            let languageChanged = new.language != settings.language
            settings = new
            new.save(to: defaults)
            if languageChanged { applyLanguage() }

        case .countdownStarted, .countdownStopped:
            // The panel follows the policy state after the effects; see `syncCountdown`.
            break

        case .log(let line):
            log.log(line)

        case .sleep:
            // The policy released every hold just before this; the sleep path needs no privilege.
            countdown.hide()
            // `pmset sleepnow` obeys SleepDisabled and still exits 0: when the release just before
            // failed or did not take, asking would only log a sleep that never happens.
            guard !readings.sleepDisabled else {
                log.log("end action: sleep skipped, SleepDisabled still reads 1")
                await notify(.endActionCancelled(action: .sleep, reason: .sleepBlocked))
                return
            }
            log.log(deps.dryRun ? "end action: sleep (dry run)" : "end action: sleep")
            let sleeper = deps.sleeper
            Task.detached {
                let result = await sleeper.sleepNow()
                deps.log.log("end action: sleep \(result.tier.rawValue)=\(result.outcome)")
            }

        case .holdDisplayAssertion(let held):
            let result = await Task.detached { Result { try deps.displayHold.setDisplayHold(held) } }.value
            if case .failure(let error) = result {
                policy.displayAssertionHeld = !held
                logFailure("display assertion \(held ? "hold" : "release") failed: \(error)")
            }

        case .lockScreen:
            let locker = deps.screenLocker
            let outcome = await Task.detached { locker.lockScreen() }.value
            log.log("lid closed: lock screen \(outcome)")

        case .notify(let event):
            await notify(event)
        }
    }

    /// Posts a notification decided by the policy, if its switch and the master switch are on. The
    /// session name is filled from the current snapshot here (the policy never sees names) and left
    /// out when names are hidden. The log gets the event code only, never the text. The end action
    /// is worded as the switch words it: a shutdown that cannot be sent is a sleep.
    func notify(_ policyEvent: NotificationEvent) async {
        let sleeps = settings.endAction.willSleep(automation: automationPermission, dryRun: dependencies.dryRun)
        let event = policyEvent.worded(willSleep: sleeps)
        guard event.isEnabled(in: settings) else {
            log.log("notification off: \(event.logLine)")
            return
        }
        let named = event.named(from: snapshot)
        let text = named.text(hideSessionNames: settings.notificationsHideNames)
        log.log("notification: \(event.logLine)")
        await dependencies.notifier.post(named, text: text)
    }

    // MARK: Notifications permission and the hint

    /// Reads the permission without asking.
    func refreshNotificationAuthorization() async {
        let fresh = await dependencies.notifier.authorization()
        updateNotificationAuthorization(fresh)
    }

    private func updateNotificationAuthorization(_ fresh: NotificationAuthorization) {
        let shown = notificationRefusedThisRun && fresh == .notDetermined ? .denied : fresh
        if shown != notificationAuthorization {
            log.log("notifications: permission \(notificationAuthorization.rawValue) -> \(shown.rawValue)")
        }
        notificationAuthorization = shown
    }

    /// macOS has not been asked about notifications yet (read without asking).
    private func notificationsNotYetAsked() async -> Bool {
        await refreshNotificationAuthorization()
        return notificationAuthorization == .notDetermined
    }

    /// The master switch in Settings. Turning it on is the one moment macOS is asked; whatever it
    /// answers, the setting follows the owner's choice and the window says plainly when macOS
    /// refuses.
    func setNotifications(_ on: Bool) async {
        if on {
            let answer = await dependencies.notifier.requestAuthorization()
            if answer == .denied { notificationRefusedThisRun = true }
            updateNotificationAuthorization(answer)
        }
        // A boolean always validates.
        perform(.setConfig(try! ConfigAssignment(.notifications, .bool(on))))
    }

    /// "Not Now" in the panel's notification hint.
    func dismissNotificationHint() {
        guard !settings.notificationHintDismissed else { return }
        hintDismissPending = true
        popover.showsNotificationHint = false
        kick()
    }

    // MARK: Language

    /// Sets the process language from the settings (the environment variable still wins) and
    /// redraws. Only the live app does it: tests share one process language.
    private func applyLanguage() {
        guard dependencies.appliesLanguage else { return }
        let preferred = UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
        let language = Language.resolve(
            environment: ProcessInfo.processInfo.environment, preference: settings.language?.rawValue,
            preferredLanguages: preferred)
        Language.setProcessLanguage(language)
        languageRevision += 1
        log.log("language: \(language.rawValue)")
    }

    // MARK: Fired shutdown

    /// Runs the tiers once. The follow-up they may hand to a detached helper is tracked in
    /// `pendingShutdown` and the marker file, so it can be cancelled, survives this app quitting,
    /// and is never started twice.
    func fireShutdown() {
        let deps = dependencies
        if let pending = pendingShutdown {
            let alive = pending.helper.map { deps.helpers.isRunning($0, named: PowerCommands.shutdownFallbackProcessName) } ?? false
            if alive || shutdownTask != nil {
                log.log("shutdown: already pending (helper \(pending.helper.map { String($0.pid) } ?? "none")), ignored")
                return
            }
        }
        countdown.hide()
        let firedAt = deps.clock.now()
        if !deps.dryRun { shutdownIssued = true }
        // The marker comes first, so a copy reopened later knows a shutdown fired.
        let pending = ShutdownPending(firedAt: firedAt)
        pendingShutdown = pending
        writeMarker(pending)
        log.log(deps.dryRun ? "shutdown: running the tiers in dry run" : "shutdown: running the tiers")
        let cancellation = ShutdownCancellation()
        shutdownCancellation = cancellation
        shutdownTask = Task { [weak self] in
            let results = await Task.detached { await deps.shutdown.execute(cancellation: cancellation) }.value
            let summary = results.map { "\($0.tier.rawValue)=\($0.outcome)" }.joined(separator: ", ")
            deps.log.log("shutdown: tiers done: \(summary)")
            self?.tiersDone(results, firedAt: firedAt, cancellation: cancellation)
        }
    }

    private func tiersDone(_ results: [ShutdownTierResult], firedAt: Date, cancellation: ShutdownCancellation) {
        guard !cancellation.isCancelled, pendingShutdown?.firedAt == firedAt else {
            // Cancelled while the tiers ran, after the event went out: nobody tracks this helper
            // any more, so it is stopped here (checked by name and start time first).
            if let pid = results.delegatedHelperPID {
                let helper = HelperProcess(pid: pid, startTime: dependencies.helpers.startTime(pid: pid))
                let signalled = dependencies.helpers.terminate(helper, named: PowerCommands.shutdownFallbackProcessName)
                log.log("shutdown: follow-up helper \(pid) of a cancelled shutdown \(signalled ? "terminated" : "already gone")")
            }
            return
        }
        shutdownTask = nil
        shutdownCancellation = nil
        guard let pid = results.delegatedHelperPID else {
            // No follow-up exists. A dry run has nothing more to show; a real run keeps the
            // marker so that nothing is held before the Mac goes down.
            if dependencies.dryRun { clearPendingShutdown() }
            return
        }
        var pending = ShutdownPending(firedAt: firedAt, helper: HelperProcess(pid: pid, startTime: dependencies.helpers.startTime(pid: pid)))
        pending.sleepDisabledResetFailed = results.contains(where: { $0.tier == .resetSleepDisabled && $0.isFailure })
        pendingShutdown = pending
        writeMarker(pending)
        syncCountdown()
        publish(now: dependencies.clock.now())
    }

    /// The owner is back (a command, work, a wake): stop the follow-up and forget the shutdown.
    /// Never called from `stop()`: quitting must leave the helper alone.
    func cancelPendingShutdown(reason: String) {
        guard pendingShutdown != nil || shutdownTask != nil || shutdownIssued else { return }
        if let helper = pendingShutdown?.helper {
            let signalled = dependencies.helpers.terminate(helper, named: PowerCommands.shutdownFallbackProcessName)
            log.log("shutdown: follow-up helper \(helper.pid) \(signalled ? "terminated" : "already gone")")
        }
        shutdownCancellation?.cancel()
        shutdownCancellation = nil
        shutdownTask?.cancel()
        shutdownTask = nil
        shutdownIssued = false
        clearPendingShutdown()
        log.log("shutdown: pending follow-up cancelled (\(reason))")
        syncCountdown()
        publish(now: dependencies.clock.now())
    }

    /// From `NSWorkspace.didWakeNotification`: the Mac slept and came back, the follow-up is over.
    func systemDidWake() {
        guard pendingShutdown != nil || shutdownIssued else { return }
        cancelPendingShutdown(reason: "the Mac woke up")
    }

    private func clearPendingShutdown() {
        pendingShutdown = nil
        try? FileManager.default.removeItem(at: dependencies.paths.shutdownPendingMarker)
    }

    private func writeMarker(_ pending: ShutdownPending) {
        do {
            try pending.write(to: dependencies.paths.shutdownPendingMarker)
        } catch {
            log.log("shutdown: marker not written: \(error)")
        }
    }

    /// At launch: a fresh marker means a shutdown fired moments ago (the follow-up helper may have
    /// reopened this app). Hold nothing, so `pmset sleepnow` is not blocked, and keep the cancel.
    private func adoptPendingShutdown(now: Date) {
        let url = dependencies.paths.shutdownPendingMarker
        guard let marker = ShutdownPending.read(from: url) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let age = now.timeIntervalSince(marker.firedAt)
        guard !dependencies.dryRun, age >= 0, age < marker.delay + ShutdownPending.adoptionWindow else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        shutdownIssued = true
        pendingShutdown = marker
        log.log("launch: shutdown fired \(Int(age)) s ago, holding nothing; follow-up helper \(marker.helper.map { String($0.pid) } ?? "none")")
    }

    /// At launch, after a crash (the file outlives only an unclean exit, in this boot): the lid
    /// hold's count, or its reached time limit, carries over while the switch is still on, so a
    /// KeepAlive relaunch cannot renew the limit.
    private func restoreLidHold() {
        let url = dependencies.paths.lidHoldRecord
        guard let record = LidHoldRecord.read(from: url) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard settings.lidAwake, record.isFromBoot(bootTime) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        lidHoldRecorded = record
        if record.timeLimitReached {
            policy.lidAwake = .releasedTimeLimit
            log.log("launch: the lid-closed hold had reached its time limit before the relaunch, still released")
        } else {
            policy.lidHoldSince = record.since
            log.log("launch: the lid-closed hold's time limit counts on from before the relaunch")
        }
    }

    /// Mirrors the lid hold's count to disk, written only when it changes.
    private func recordLidHold(now: Date) {
        let wanted: LidHoldRecord? = if policy.lidAwake == .releasedTimeLimit {
            LidHoldRecord(since: lidHoldRecorded?.since ?? now, timeLimitReached: true, bootTime: bootTime)
        } else if let since = policy.lidHoldSince {
            LidHoldRecord(since: since, timeLimitReached: false, bootTime: bootTime)
        } else {
            nil
        }
        guard wanted != lidHoldRecorded else { return }
        let url = dependencies.paths.lidHoldRecord
        do {
            if let wanted { try wanted.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            lidHoldRecorded = wanted
        } catch {
            logFailure("lid hold record not written: \(error)")
        }
    }

    /// Ends the pending state once it has outlived its follow-up, and cancels it when work is back.
    private func reviewPendingShutdown(now: Date, workPresent: Bool) {
        guard let pending = pendingShutdown else { return }
        if now.timeIntervalSince(pending.sleepAt) > ShutdownPending.displayLinger {
            cancelPendingShutdown(reason: "expired")
        } else if workPresent, pending.helper != nil {
            cancelPendingShutdown(reason: "work present")
        }
    }

    private func noteWriteFailure(value: Bool, at now: Date) {
        let failures = writeRetry?.value == value ? (writeRetry?.failures ?? 0) + 1 : 1
        writeRetry = WriteRetry(value: value, failures: failures, lastFailureAt: now)
    }

    /// Once the backoff after a failed write has passed, makes the policy believe the value was
    /// not written, so the coming step emits it again if it still wants it. A release refused by
    /// sudo comes back once the privilege is `.installed` again, or once per refresh interval.
    private func armDueRetry(now: Date) {
        let restored = privilegeRestored
        privilegeRestored = false
        if let blockedAt = releaseBlockedAt, !policy.sleepDisabledRequested,
           restored || now.timeIntervalSince(blockedAt) >= Self.privilegeRefreshInterval {
            releaseBlockedAt = now
            policy.sleepDisabledRequested = true
            return
        }
        guard let retry = writeRetry,
              now.timeIntervalSince(retry.lastFailureAt) >= Self.retryDelay(afterFailures: retry.failures),
              policy.sleepDisabledRequested == retry.value
        else { return }
        policy.sleepDisabledRequested = !retry.value
    }

    private func logFailure(_ line: String) {
        guard line != lastFailure else { return }
        lastFailure = line
        log.log(line)
    }

    private func updatePrivilege(_ fresh: PrivilegeStatus, at now: Date) {
        if fresh != privilege { log.log("privilege: \(privilege.rawValue) -> \(fresh.rawValue)") }
        if fresh == .installed, privilege != .installed { privilegeRestored = true }
        privilege = fresh
        privilegeCheckedAt = now
    }

    private func updateOlderRule(_ fresh: Bool) {
        if fresh != olderRuleGrantsShutdown {
            log.log(fresh
                ? "privilege: the rule of an earlier version is in place, it also grants a shutdown without a password"
                : "privilege: the rule of an earlier version is gone")
        }
        olderRuleGrantsShutdown = fresh
    }

    /// One line when the scan turns blind or uncertain, and one when it is clean again.
    private func logScanHealth() {
        let summary = snapshot.summary
        var health = ""
        if summary.scanFailed { health += "sessions unreadable; " }
        if summary.uncertainCount > 0 { health += "\(summary.uncertainCount) sessions in an unknown state or format; " }
        guard health != (lastScanHealth ?? "") else { return }
        log.log(health.isEmpty ? "scan: clean again" : "scan: \(health)shutdown held off")
        lastScanHealth = health
    }

    private func logWorkChange(now: Date) {
        let present = WorkRule.isWorkPresent(snapshot.summary, now: now, waitingPatience: settings.waitingPatience)
        guard present != lastWorkPresent else { return }
        lastWorkPresent = present
        log.log(present
            ? "work: present, \(snapshot.agentCount) agents, \(snapshot.waitingSessions.count) waiting"
            : "work: none")
    }

    /// A shutdown is armed or counting down with the end action "shut down": what it says (shut
    /// down or sleep) depends on the Automation permission as it is right now.
    private var shutdownWordingFollowsPermission: Bool {
        guard settings.endAction == .shutdown, !dependencies.dryRun else { return false }
        switch policy.shutdown {
        case .armed, .countdown: return true
        case .disarmed: return false
        }
    }

    private func syncCountdown() {
        if case .countdown(_, let endsAt) = policy.shutdown {
            let sleeps = settings.endAction.willSleep(automation: automationPermission, dryRun: dependencies.dryRun)
            countdown.show(
                endsAt: endsAt, kind: .endAction(settings.endAction.worded(willSleep: sleeps)), sound: settings.countdownSound
            ) { [weak self] in self?.perform(.cancelCountdown) }
        } else if let pending = pendingShutdown, pending.helper != nil, !stopped {
            countdown.showPending(sleepAt: pending.sleepAt) { [weak self] in self?.perform(.cancelCountdown) }
        } else if countdown.isVisible {
            countdown.hide()
        }
    }

    private func publish(now: Date) {
        popover = PopoverState(
            snapshot: snapshot, policy: policy, settings: settings, power: readings, now: now,
            launchAtLogin: launchAtLogin, dryRun: dependencies.dryRun, pendingShutdown: pendingShutdown,
            automationPermission: automationPermission,
            privilege: privilege, ownsSleepDisabled: ownsSleepDisabled,
            controlSocketUnavailable: controlSocketUnavailable, privilegeInstallProblem: privilegeInstallProblem,
            olderRuleGrantsShutdown: olderRuleGrantsShutdown, loginItemRefused: loginItemRefused)
        if hintDismissPending { popover.showsNotificationHint = false }
    }

    /// A countdown runs: the end action cannot change.
    var endActionLocked: Bool {
        if case .countdown = policy.shutdown { return true }
        return false
    }

    /// Whether arming with `action` (nil: the setting) would use the graceful shutdown, which is the
    /// only end action that may need the Automation consent.
    private func armingShutsDown(_ action: EndAction?) -> Bool {
        (action ?? settings.endAction) == .shutdown
    }

    /// What the Settings window draws.
    var settingsState: SettingsState {
        SettingsState(settings: settings, notificationAuthorization: notificationAuthorization, endActionLocked: endActionLocked)
    }

    var settingsActions: SettingsActions {
        SettingsActions(
            apply: { [weak self] assignment in self?.applyFromWindow(assignment) },
            setNotifications: { [weak self] on in Task { await self?.setNotifications(on) } })
    }

    /// A setting from the Settings window or the selector: the end action stays put during a countdown.
    func applyFromWindow(_ assignment: ConfigAssignment) {
        if assignment.key == .endAction, endActionLocked, assignment.value != ConfigKey.endAction.value(in: settings) {
            log.log("settings: end action change refused during the countdown")
            return
        }
        perform(.setConfig(assignment))
    }

    /// `StuckAwake`: our 1 that sudo no longer lets us reset.
    var sleepDisabledStuck: Bool {
        StuckAwake.isStuck(privilege: privilege, ownsSleepDisabled: ownsSleepDisabled, sleepDisabled: readings.sleepDisabled)
    }

    // MARK: Commands

    /// From the popover: queue the command and tick at once so the switch answers immediately.
    func perform(_ command: UserCommand) {
        // The policy ignores disarm and cancel once disarmed, so the fired shutdown's follow-up
        // is cancelled here; any command means the owner is at the Mac.
        cancelPendingShutdown(reason: "user command")
        pendingCommands.append(command)
        kick()
        if case .armShutdown(_, let action) = command, armingShutsDown(action) {
            Task { _ = await askAutomationConsentIfNeeded() }
        }
    }

    /// Arming in real mode: when the graceful shutdown would need the Automation consent, open the
    /// macOS dialog now, while the owner is at the Mac, rather than at shutdown time. The dialog
    /// blocks its caller until answered, so it runs on its own thread and is never awaited here
    /// (a socket reply must not wait for it). macOS does not ask again after a refusal: denied
    /// only warns.
    func askAutomationConsentIfNeeded() async -> AutomationConsent {
        guard !dependencies.dryRun else { return .unknown }
        let shutdown = dependencies.shutdown
        let permission = await Task.detached { shutdown.appleEventPermission() }.value
        updateAutomationPermission(permission)
        switch permission {
        case .granted: return .granted
        case .denied: return .denied
        case .unknown: return .unknown
        case .wouldPrompt:
            guard !consentRequestInFlight else { return .requested }
            consentRequestInFlight = true
            log.log("shutdown: asking for the Automation consent")
            let consent = dependencies.consent
            Thread.detachNewThread { [weak self] in
                let answer = consent.requestConsent()
                let fresh = shutdown.appleEventPermission()
                Task { @MainActor [weak self] in self?.consentRequestFinished(answer: answer, fresh: fresh) }
            }
            return .requested
        }
    }

    private func consentRequestFinished(answer: AppleEventPermission, fresh: AppleEventPermission) {
        consentRequestInFlight = false
        log.log("shutdown: Automation consent answered \(answer.rawValue)")
        updateAutomationPermission(fresh == .unknown ? answer : fresh)
        syncCountdown()
        publish(now: dependencies.clock.now())
    }

    private func updateAutomationPermission(_ fresh: AppleEventPermission) {
        if fresh != automationPermission {
            log.log("automation: \(automationPermission.rawValue) -> \(fresh.rawValue)")
        }
        automationPermission = fresh
    }

    /// The control socket handler runs on the cooperative pool; the work happens on the main actor.
    nonisolated func handle(_ request: ControlRequest, language: Language) async -> ControlResponse {
        await respond(to: request, language: language)
    }

    /// The reply's sentences are written in `language` (what the request asked for). Only the
    /// synchronous building of a reply runs in that language, so nothing the request starts (a
    /// tick, the countdown panel) is drawn in it.
    func respond(to request: ControlRequest, language: Language = .english) async -> ControlResponse {
        let text = language.strings
        guard !stopped else { return .failure(.refused, text.appQuitting) }
        switch request {
        case .status:
            if !hasTicked { await tickNow() }
            return .success(statusReport(language: language))
        case .doctor:
            return .success(await doctorReport(language: language))
        case .requiringDryRun(let inner):
            // Sent by `lasttrack --dry-run`: refused before anything is queued unless this is one.
            guard dependencies.dryRun else {
                log.log("control: refused a request meant for a dry run (\(inner.unwrapped))")
                return .failure(.refused, text.dryRunRequiredReply)
            }
            return await respond(to: inner.unwrapped, language: language)
        case .config:
            return .success(ConfigReport(app: .running, settings: settings))
        case .setConfig(let assignment)
            where assignment.key == .endAction && endActionLocked
            && assignment.value != ConfigKey.endAction.value(in: settings):
            return .failure(.refused, text.endActionLocked)
        case .armShutdown(_, let action?) where endActionLocked && action != settings.endAction:
            return .failure(.refused, text.endActionLocked)
        case .setLidAwake, .setKeepAwakeWhileWorking, .armShutdown, .disarmShutdown, .cancelCountdown,
             .startManualHold, .stopManualHold, .setConfig:
            if case .setConfig(let assignment) = request, assignment.key == .notifications,
               assignment.value == .bool(true), !settings.notificationsEnabled, await notificationsNotYetAsked() {
                // Turned on here, nothing would ever ask macOS and every notification would be
                // dropped while the switch says on.
                log.log("control: notifications on refused, macOS not asked yet")
                return .failure(.refused, text.notificationsNeedSettingsReply)
            }
            if case .setLidAwake(true, _) = request {
                if privilege != .installed { await refreshPrivilege() }
                guard privilege == .installed else {
                    log.log("control: lid-awake refused, privilege \(privilege.rawValue)")
                    return .failure(.permissionMissing, text.permissionMissingReply)
                }
            }
            guard let command = request.userCommand else {
                return .failure(.badRequest, text.unknownRequest)
            }
            cancelPendingShutdown(reason: "control request")
            // The consent check only probes (its dialog runs detached and is never awaited), and
            // runs alongside the tick rather than before it.
            let consentCheck: Task<AutomationConsent, Never>? = if case .armShutdown(_, let action) = command,
                armingShutsDown(action) {
                Task { await askAutomationConsentIfNeeded() }
            } else {
                nil
            }
            await withCheckedContinuation { continuation in
                guard !stopped else { return continuation.resume() }
                pendingCommands.append(command)
                commandWaiters.append(continuation)
                kick()
            }
            let consent = await consentCheck?.value
            guard !stopped else { return .failure(.refused, text.appQuitting) }
            var response = ControlResponse.success(statusReport(language: language))
            response.automationConsent = consent
            response.warning = Language.withLanguage(language) {
                // An unread consent also sleeps the Mac instead; a dry run reads none.
                consent?.warning ?? (consent == .unknown && !dependencies.dryRun ? AutomationConsent.notGrantedWarning : nil)
            }
            if case .setConfig = command { response.config = ConfigReport(app: .running, settings: settings) }
            return response
        }
    }

    func statusReport(language: Language = .english) -> StatusReport {
        Language.withLanguage(language) {
            StatusReport(
                app: .running, snapshot: snapshot, now: dependencies.clock.now(), settings: settings,
                policy: policy, power: readings, dryRun: dependencies.dryRun, pendingShutdown: pendingShutdown,
                sleepDisabledProblem: sleepDisabledStuck ? .stuck : sleepDisabledProblem,
                automationPermission: automationPermission)
        }
    }

    private func refreshPrivilege() async {
        let power = dependencies.power
        let fresh = await Task.detached { (power.privilegeStatus(), power.olderRuleGrantsShutdown()) }.value
        updatePrivilege(fresh.0, at: dependencies.clock.now())
        updateOlderRule(fresh.1)
    }

    func doctorReport(language: Language = .english) async -> DoctorReport {
        let deps = dependencies
        let probed = await Task.detached {
            (
                privilege: deps.power.privilegeStatus(),
                olderRule: deps.power.olderRuleGrantsShutdown(),
                appleEvent: deps.shutdown.appleEventPermission(),
                claude: ClaudeVersion.newest(in: deps.paths.claudeSessions),
                owns: !deps.paths.existingOwnershipFlags().isEmpty,
                sleepDisabled: deps.power.readings().sleepDisabled,
                bootReset: BootResetDaemon.isInstalled,
                password: deps.screenLocker.passwordRequiredImmediately()
            )
        }.value
        await refreshNotificationAuthorization()
        updatePrivilege(probed.privilege, at: deps.clock.now())
        updateOlderRule(probed.olderRule)

        let t = language.strings
        var notes: [String] = []
        if deps.dryRun {
            notes.append(t.dryRunNote)
            notes.append(t.dryRunSudoersNote)
        }
        if snapshot.scanFailed {
            notes.append(t.scanFailedNote)
        }
        if snapshot.uncertainCount > 0 {
            notes.append(t.uncertainNote(snapshot.uncertainCount))
        }
        for root in snapshot.skippedClaudeRoots {
            notes.append(t.skippedClaudeRootNote(path: root))
        }
        for root in snapshot.skippedCodexRoots {
            notes.append(t.skippedCodexRootNote(path: root))
        }
        switch policy.idleAwake {
        case .holding: notes.append(t.idlePreventedNote)
        case .off: notes.append(t.idleOffNote)
        default: break
        }
        if StuckAwake.isStuck(privilege: probed.privilege, ownsSleepDisabled: probed.owns, sleepDisabled: probed.sleepDisabled) {
            notes.append(t.stuckDoctorNote)
        } else if probed.privilege == .installed, !probed.bootReset, !deps.dryRun {
            notes.append(t.bootResetMissingNote(path: BootResetDaemon.path))
        } else if probed.privilege == .missing {
            notes.append(t.sudoersMissingNote)
        }
        if probed.olderRule, !deps.dryRun {
            notes.append(t.olderRuleNote)
        }
        // The panel says it in a line; the complete rule is here while the problem stands.
        if let problem = privilegeInstallProblem {
            notes.append(t.privilegeInstallDetail(problem))
        }
        if !deps.dryRun { updateAutomationPermission(probed.appleEvent) }
        switch probed.appleEvent {
        case .wouldPrompt: notes.append(t.consentNotYetAskedNote)
        case .denied: notes.append(t.consentDeniedNote)
        default: break
        }
        if settings.lockOnLidClose, probed.password == false {
            notes.append(t.lockWithoutPasswordNote)
        }
        if LoginItemRefusal(executable: deps.runningExecutable, volume: deps.volumeTraits) != nil {
            notes.append(t.notInstalledCopyNote)
        }
        switch launchAgent.state {
        case .missingProgram(let path?): notes.append(t.loginItemMissingNote(path: path))
        case .otherCopy(let path): notes.append(t.loginItemOtherCopyNote(path: path))
        case .absent, .current, .missingProgram(nil): break
        }

        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DoctorReport(
            // A dry run assumes the rule rather than running sudo, so it cannot vouch for it.
            privilegeRule: deps.dryRun ? .unknown : probed.privilege, appleEventPermission: probed.appleEvent,
            loginItem: launchAtLogin ? .enabled : .disabled,
            appVersion: LastTrackVersion.current, cliVersion: LastTrackVersion.current,
            macOSVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            claudeVersion: probed.claude, dryRun: deps.dryRun, ownsSleepDisabled: probed.owns,
            bootResetInstalled: probed.bootReset, notes: notes, notificationAuthorization: notificationAuthorization,
            claudeRoots: snapshot.claudeRoots.isEmpty
                ? [deps.paths.claudeDirectory.path(percentEncoded: false)] : snapshot.claudeRoots,
            passwordRequiredImmediately: probed.password)
    }

    // MARK: Popover actions

    func setLaunchAtLogin(_ on: Bool) {
        guard on != launchAtLogin else { return }
        loginItemRefused = false
        if dependencies.writesLaunchAgent {
            if on, let refusal = LoginItemRefusal(executable: dependencies.runningExecutable, volume: dependencies.volumeTraits) {
                log.log("login item: refused, \(refusal.logReason)")
                loginItemRefused = true
                publish(now: dependencies.clock.now())
                return
            }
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
    /// A failure other than a cancel is shown under the lid-closed switch until the next attempt.
    func installPrivilege() {
        guard !installingPrivilege else { return }
        installingPrivilege = true
        privilegeInstallProblem = nil
        publish(now: dependencies.clock.now())
        let deps = dependencies
        Task {
            let result = await Task.detached { Result { try deps.power.installPrivilegeRule() } }.value
            installingPrivilege = false
            switch result {
            case .success: break
            case .failure(let error):
                privilegeInstallProblem = PrivilegeInstallProblem(error)
                if privilegeInstallProblem != nil { log.log("privilege: install failed: \(error)") }
            }
            await refreshPrivilege()
            publish(now: dependencies.clock.now())
            kick()
        }
    }

    /// "Restore sleep": the one administrator prompt, started by the owner only, that resets
    /// our SleepDisabled = 1 (and removes the rule that no longer answers). The tick loop, the quit
    /// path, the watchdog and the launch reconcile never call this.
    func resetSleepDisabled() async {
        guard !resettingSleep else { return }
        resettingSleep = true
        defer { resettingSleep = false }
        let deps = dependencies
        let result = await Task.detached { Result { try deps.power.removePrivilegeRule() } }.value
        switch result {
        case .success:
            releaseBlockedAt = nil
            writeRetry = nil
            sleepDisabledProblem = nil
            policy.sleepDisabledRequested = false
            log.log("SleepDisabled reset by the owner's administrator prompt")
        case .failure(let error as PowerControlError) where error == .userCancelled: break
        case .failure(let error): log.log("SleepDisabled reset prompt failed: \(error)")
        }
        await refreshPrivilege()
        await tickNow()
    }

    var actions: PopoverActions {
        PopoverActions(
            setShutdownArmed: { [weak self] armed in self?.perform(armed ? .armShutdown(grace: nil) : .disarmShutdown) },
            // The popover has no scope control: its "on" always means while agents work.
            setLidAwake: { [weak self] on in self?.perform(.setLidAwake(on: on, scope: on ? .agents : nil)) },
            requestPermission: { [weak self] in self?.installPrivilege() },
            cancelCountdown: { [weak self] in self?.perform(.cancelCountdown) },
            setLaunchAtLogin: { [weak self] on in self?.setLaunchAtLogin(on) },
            setKeepAwakeWhileWorking: { [weak self] on in self?.perform(.setKeepAwakeWhileWorking(on)) },
            resetSleep: { [weak self] in Task { await self?.resetSleepDisabled() } },
            quit: { [weak self] in self?.onQuit() },
            setEndAction: { [weak self] action in self?.applyFromWindow(.endAction(action)) },
            startManualHold: { [weak self] span in self?.perform(.startManualHold(span)) },
            stopManualHold: { [weak self] in self?.perform(.stopManualHold) },
            chooseManualHoldTime: { [weak self] in self?.onChooseClockTime() },
            openSettings: { [weak self] in self?.onOpenSettings() },
            dismissNotificationHint: { [weak self] in self?.dismissNotificationHint() },
            showSessionApp: { [weak self] pid in self?.showSessionApp(pid) })
    }

    /// A click on a session row.
    func showSessionApp(_ pid: Int32) {
        guard pid > 0 else { return }
        let activated = dependencies.activator.activateApplication(owning: pid)
        if !activated { log.log("rows: no application found above pid \(pid)") }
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

/// One scan, run on a dispatch thread and raced against a deadline: the first of the two resumes
/// the waiting tick. Dispatch rather than a task, so a scan that never returns holds a thread of
/// its own and none of the pool the tasks share.
private final class ScanRun: Sendable {
    private struct State {
        var waiter: CheckedContinuation<Snapshot?, Never>?
        var answer: Snapshot?
    }
    private let state = Locked(State())

    /// The scan has returned, in time or not.
    var hasReturned: Bool { answer != nil }

    /// What the scan returned, nil until it has.
    var answer: Snapshot? { state.withLock { $0.answer } }

    func result(within deadline: TimeInterval, scan: @escaping @Sendable () -> Snapshot) async -> Snapshot? {
        await withCheckedContinuation { continuation in
            state.withLock { $0.waiter = continuation }
            DispatchQueue.global(qos: .utility).async {
                let snapshot = scan()
                self.resume(with: snapshot, returned: true)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + deadline) {
                self.resume(with: nil, returned: false)
            }
        }
    }

    private func resume(with snapshot: Snapshot?, returned: Bool) {
        let waiter = state.withLock { state in
            if returned { state.answer = snapshot }
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume(returning: snapshot)
    }
}
