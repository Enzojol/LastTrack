import Foundation

public enum AppPresence: String, Codable, Equatable, Sendable {
    case running
    /// The CLI scanned by itself; switches and power are then null.
    case notRunning
}

/// The documented `status` JSON (schema 1), returned by the socket and printed by
/// `lasttrack status --json`. Keys are always present; unknown values are `null`.
///
/// ```
/// {
///   "schema": 1,
///   "app": "running" | "notRunning",
///   "generatedAt": "2026-12-06T02:00:00Z",
///   "dryRun": false | null,
///   "work": {"present": true, "agentCount": 11, "sessionCount": 2, "waitingCount": 1,
///            "uncertainCount": 0, "scanFailed": false, "waitingHoldSeconds": 420 | null},
///   "lidAwake": {"enabled": true, "scope": "agents" | "always",
///                "state": "off" | "needsPermission" | "ready" | "holding" | "releasedBattery" | "releasedThermal"
///                         | "releasedTimeLimit",
///                "detail": "on", "problem": null | "...", "capHours": 12} | null,
///   "idleSleep": {"setting": true, "state": "off" | "ready" | "holding" | "releasedBattery" | "releasedThermal",
///                 "prevented": true, "detail": "idle sleep prevented: agents at work"} | null,
///   "shutdown": {"state": "disarmed" | "waitingForAgent" | "armed" | "countdown",
///                "endAction": "shutdown" | "sleep", "willSleep": false,
///                "detail": "armed, shuts down 2 min after the last agent",
///                "graceSeconds": 120 | null, "secondsLeft": 43 | null,
///                "pendingFallback": {"pid": 4242 | null, "firedAt": "..."} | null} | null,
///   "manualHold": {"active": true, "endsAt": "..." | null, "secondsLeft": 7140 | null,
///                  "detail": "on, 1 h 59 left"} | null,
///   "display": {"setting": false, "held": false} | null,
///   "power": {"onBattery": false, "batteryPercent": 82 | null,
///             "thermal": "nominal" | "fair" | "serious" | "critical",
///             "lidClosed": false, "sleepDisabled": true, "batteryUnreadable": false,
///             "externalDisplayConnected": false} | null,
///   "sessions": [{"id": "...", "pid": 11773, "name": "...", "status": "busy" | "idle" | "waiting" | "unknown",
///                 "since": "...", "elapsedSeconds": 3840, "cwd": "/Users/...", "backgroundShells": 0,
///                 "activeShells": 0, "idleShells": 0, "suspended": false,
///                 "tool": "claudeCode" | "codex" | "other", "source": "sessionFile" | "rollout" | "process",
///                 "profile": ".claude" | null,
///                 "children": [{"id": "...", "name": "...", "kind": "agent" | "workflow",
///                               "phase": "Build" | null, "since": "...", "elapsedSeconds": 600}]}],
///   "waiting": [{"id": "...", "pid": 3220, "name": "...", "since": "...", "elapsedSeconds": 120,
///                "waitingFor": "input needed" | null, "tool": "claudeCode", "profile": null}]
/// }
/// ```
/// `willSleep` is true when the Mac will really be put to sleep: `endAction` is `sleep`, or it is
/// `shutdown` and the Automation permission the graceful request needs is not granted.
/// Keys added after the first release (`capHours`, `endAction`, `willSleep`, `manualHold`, `display`,
/// `externalDisplayConnected`, `tool`, `source`, `profile`) are additions within schema 1: no key
/// changed meaning. The tool is under `tool` because `kind` already names a child's kind.
/// `sessions` lists working sessions only, longest-running first; children longest-running first.
/// `work.present` follows `WorkRule.isWorkPresent` (waiting sessions count for `waitingPatience`).
/// `detail` and `problem` are sentences for a person, in the language the report was built in
/// (`Language.current`): the app answers the socket in English unless the request names another
/// language, and `--json` always asks for English, so the JSON never changes with the language.
public struct StatusReport: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public var schema: Int
    public var app: AppPresence
    public var generatedAt: Date
    public var dryRun: Bool?
    public var work: Work
    public var lidAwake: LidAwake?
    /// Correction D: idle sleep prevented while agents work. Null when the app is not running.
    public var idleSleep: IdleSleep?
    public var shutdown: Shutdown?
    /// The manual hold; null when the app is not running.
    public var manualHold: ManualHoldReport?
    /// `keepDisplayOn` and whether the display assertion is held; null when the app is not running.
    public var display: Display?
    public var power: PowerReadings?
    public var sessions: [Session]
    public var waiting: [Waiting]

    public struct ManualHoldReport: Codable, Equatable, Sendable {
        public var active: Bool
        public var endsAt: Date?
        public var secondsLeft: Int?
        public var detail: String

        public init(active: Bool, endsAt: Date?, secondsLeft: Int?, detail: String) {
            self.active = active
            self.endsAt = endsAt
            self.secondsLeft = secondsLeft
            self.detail = detail
        }

        private enum CodingKeys: String, CodingKey { case active, endsAt, secondsLeft, detail }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(active, forKey: .active)
            try c.encode(endsAt, forKey: .endsAt)
            try c.encode(secondsLeft, forKey: .secondsLeft)
            try c.encode(detail, forKey: .detail)
        }
    }

    public struct Display: Codable, Equatable, Sendable {
        /// `keepDisplayOn`.
        public var setting: Bool
        /// The display assertion is held right now.
        public var held: Bool

        public init(setting: Bool, held: Bool) {
            self.setting = setting
            self.held = held
        }
    }

    public struct Work: Codable, Equatable, Sendable {
        public var present: Bool
        public var agentCount: Int
        public var sessionCount: Int
        public var waitingCount: Int
        /// Live sessions whose state cannot be told (unknown status, unrecognized file format):
        /// they hold off the shutdown.
        public var uncertainCount: Int
        /// The sessions could not be read: the shutdown is held off.
        public var scanFailed: Bool
        /// Seconds until the last waiting session stops counting as work (`waitingPatience` minus
        /// how long it has waited), null when no waiting session counts.
        public var waitingHoldSeconds: Int?

        public init(
            present: Bool, agentCount: Int, sessionCount: Int, waitingCount: Int, uncertainCount: Int = 0,
            scanFailed: Bool = false, waitingHoldSeconds: Int? = nil
        ) {
            self.present = present
            self.agentCount = agentCount
            self.sessionCount = sessionCount
            self.waitingCount = waitingCount
            self.uncertainCount = uncertainCount
            self.scanFailed = scanFailed
            self.waitingHoldSeconds = waitingHoldSeconds
        }

        private enum CodingKeys: String, CodingKey {
            case present, agentCount, sessionCount, waitingCount, uncertainCount, scanFailed, waitingHoldSeconds
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(present, forKey: .present)
            try c.encode(agentCount, forKey: .agentCount)
            try c.encode(sessionCount, forKey: .sessionCount)
            try c.encode(waitingCount, forKey: .waitingCount)
            try c.encode(uncertainCount, forKey: .uncertainCount)
            try c.encode(scanFailed, forKey: .scanFailed)
            try c.encode(waitingHoldSeconds, forKey: .waitingHoldSeconds)
        }
    }

    public struct LidAwake: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var scope: LidAwakeScope
        public var state: String
        public var detail: String
        /// SleepDisabled is not what the switch asks (a write failing, a release that does
        /// not take, a 1 that cannot be reset), whatever the switch says. Null when all is well.
        public var problem: String?
        /// `lidHoldCapHours`, 0 for no limit.
        public var capHours: Int

        public init(
            enabled: Bool, scope: LidAwakeScope, state: String, detail: String, problem: String? = nil,
            capHours: Int = Settings.defaults.lidHoldCapHours
        ) {
            self.enabled = enabled
            self.scope = scope
            self.state = state
            self.detail = detail
            self.problem = problem
            self.capHours = capHours
        }

        private enum CodingKeys: String, CodingKey { case enabled, scope, state, detail, problem, capHours }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try c.decode(Bool.self, forKey: .enabled)
            scope = try c.decode(LidAwakeScope.self, forKey: .scope)
            state = try c.decode(String.self, forKey: .state)
            detail = try c.decode(String.self, forKey: .detail)
            problem = try c.decodeIfPresent(String.self, forKey: .problem)
            capHours = try c.decodeIfPresent(Int.self, forKey: .capHours) ?? Settings.defaults.lidHoldCapHours
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(enabled, forKey: .enabled)
            try c.encode(scope, forKey: .scope)
            try c.encode(state, forKey: .state)
            try c.encode(detail, forKey: .detail)
            try c.encode(problem, forKey: .problem)
            try c.encode(capHours, forKey: .capHours)
        }
    }

    public struct IdleSleep: Codable, Equatable, Sendable {
        /// `keepAwakeWhileWorking`.
        public var setting: Bool
        /// `IdleAwakeState.code`.
        public var state: String
        /// The assertion is held right now.
        public var prevented: Bool
        /// `IdleAwakeState.detail`.
        public var detail: String

        public init(setting: Bool, state: String, prevented: Bool, detail: String) {
            self.setting = setting
            self.state = state
            self.prevented = prevented
            self.detail = detail
        }
    }

    public struct Shutdown: Codable, Equatable, Sendable {
        public var state: String
        /// `Settings.endAction`: what the switch does, armed or not.
        public var endAction: EndAction
        /// The end action will be a sleep (`EndAction.willSleep`); `detail` is worded for it.
        public var willSleep: Bool
        public var detail: String
        public var graceSeconds: Int?
        public var secondsLeft: Int?
        /// Set after a shutdown fired while its follow-up may still put the Mac to sleep.
        public var pendingFallback: PendingFallback?

        public struct PendingFallback: Codable, Equatable, Sendable {
            public var pid: Int32?
            public var firedAt: Date

            public init(pid: Int32?, firedAt: Date) {
                self.pid = pid
                self.firedAt = firedAt
            }

            private enum CodingKeys: String, CodingKey { case pid, firedAt }

            public func encode(to encoder: any Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(pid, forKey: .pid)
                try c.encode(firedAt, forKey: .firedAt)
            }
        }

        public init(
            state: String, detail: String, graceSeconds: Int?, secondsLeft: Int?, pendingFallback: PendingFallback? = nil,
            endAction: EndAction = .shutdown, willSleep: Bool? = nil
        ) {
            self.state = state
            self.endAction = endAction
            self.willSleep = willSleep ?? (endAction == .sleep)
            self.detail = detail
            self.graceSeconds = graceSeconds
            self.secondsLeft = secondsLeft
            self.pendingFallback = pendingFallback
        }

        /// The action the texts are worded for: `sleep` whenever the Mac will sleep.
        public var wordedAction: EndAction { endAction.worded(willSleep: willSleep) }

        private enum CodingKeys: String, CodingKey { case state, endAction, willSleep, detail, graceSeconds, secondsLeft, pendingFallback }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            state = try c.decode(String.self, forKey: .state)
            endAction = try c.decodeIfPresent(EndAction.self, forKey: .endAction) ?? .shutdown
            willSleep = try c.decodeIfPresent(Bool.self, forKey: .willSleep) ?? (endAction == .sleep)
            detail = try c.decode(String.self, forKey: .detail)
            graceSeconds = try c.decodeIfPresent(Int.self, forKey: .graceSeconds)
            secondsLeft = try c.decodeIfPresent(Int.self, forKey: .secondsLeft)
            pendingFallback = try c.decodeIfPresent(PendingFallback.self, forKey: .pendingFallback)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(state, forKey: .state)
            try c.encode(endAction, forKey: .endAction)
            try c.encode(willSleep, forKey: .willSleep)
            try c.encode(detail, forKey: .detail)
            try c.encode(graceSeconds, forKey: .graceSeconds)
            try c.encode(secondsLeft, forKey: .secondsLeft)
            try c.encode(pendingFallback, forKey: .pendingFallback)
        }
    }

    public struct Child: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var kind: ChildKind
        public var phase: String?
        public var since: Date
        public var elapsedSeconds: Int

        private enum CodingKeys: String, CodingKey { case id, name, kind, phase, since, elapsedSeconds }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(kind, forKey: .kind)
            try c.encode(phase, forKey: .phase)
            try c.encode(since, forKey: .since)
            try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
        }
    }

    public struct Session: Codable, Equatable, Sendable {
        public var id: String
        public var pid: Int32
        public var name: String
        public var status: SessionStatus
        public var since: Date
        public var elapsedSeconds: Int
        public var cwd: String
        public var backgroundShells: Int
        /// Background shells that count as activity, and those idle for a long while (ignored for
        /// the holds, still holding off the shutdown). They add up to `backgroundShells`.
        public var activeShells: Int
        public var idleShells: Int
        public var children: [Child]
        /// The process is stopped: listed and holding off the shutdown, keeping nothing awake.
        public var suspended: Bool
        /// `AgentSession.kind`, under `tool` in the JSON.
        public var tool: AgentKind
        public var source: SessionSource
        public var profile: String?

        public init(
            id: String, pid: Int32, name: String, status: SessionStatus, since: Date, elapsedSeconds: Int, cwd: String,
            backgroundShells: Int, activeShells: Int, idleShells: Int, children: [Child], suspended: Bool,
            tool: AgentKind = .claudeCode, source: SessionSource = .sessionFile, profile: String? = nil
        ) {
            self.id = id
            self.pid = pid
            self.name = name
            self.status = status
            self.since = since
            self.elapsedSeconds = elapsedSeconds
            self.cwd = cwd
            self.backgroundShells = backgroundShells
            self.activeShells = activeShells
            self.idleShells = idleShells
            self.children = children
            self.suspended = suspended
            self.tool = tool
            self.source = source
            self.profile = profile
        }

        private enum CodingKeys: String, CodingKey {
            case id, pid, name, status, since, elapsedSeconds, cwd, backgroundShells, activeShells, idleShells
            case children, suspended, tool, source, profile
        }

        /// The tool keys are optional on the wire: a report from an older app lacks them.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            pid = try c.decode(Int32.self, forKey: .pid)
            name = try c.decode(String.self, forKey: .name)
            status = try c.decode(SessionStatus.self, forKey: .status)
            since = try c.decode(Date.self, forKey: .since)
            elapsedSeconds = try c.decode(Int.self, forKey: .elapsedSeconds)
            cwd = try c.decode(String.self, forKey: .cwd)
            backgroundShells = try c.decode(Int.self, forKey: .backgroundShells)
            activeShells = try c.decode(Int.self, forKey: .activeShells)
            idleShells = try c.decode(Int.self, forKey: .idleShells)
            children = try c.decode([Child].self, forKey: .children)
            suspended = try c.decode(Bool.self, forKey: .suspended)
            tool = try c.decodeIfPresent(AgentKind.self, forKey: .tool) ?? .claudeCode
            source = try c.decodeIfPresent(SessionSource.self, forKey: .source) ?? .sessionFile
            profile = try c.decodeIfPresent(String.self, forKey: .profile)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(pid, forKey: .pid)
            try c.encode(name, forKey: .name)
            try c.encode(status, forKey: .status)
            try c.encode(since, forKey: .since)
            try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
            try c.encode(cwd, forKey: .cwd)
            try c.encode(backgroundShells, forKey: .backgroundShells)
            try c.encode(activeShells, forKey: .activeShells)
            try c.encode(idleShells, forKey: .idleShells)
            try c.encode(children, forKey: .children)
            try c.encode(suspended, forKey: .suspended)
            try c.encode(tool, forKey: .tool)
            try c.encode(source, forKey: .source)
            try c.encode(profile, forKey: .profile)
        }
    }

    public struct Waiting: Codable, Equatable, Sendable {
        public var id: String
        public var pid: Int32
        public var name: String
        public var since: Date
        public var elapsedSeconds: Int
        public var waitingFor: String?
        public var tool: AgentKind
        public var profile: String?

        public init(
            id: String, pid: Int32, name: String, since: Date, elapsedSeconds: Int, waitingFor: String?,
            tool: AgentKind = .claudeCode, profile: String? = nil
        ) {
            self.id = id
            self.pid = pid
            self.name = name
            self.since = since
            self.elapsedSeconds = elapsedSeconds
            self.waitingFor = waitingFor
            self.tool = tool
            self.profile = profile
        }

        private enum CodingKeys: String, CodingKey { case id, pid, name, since, elapsedSeconds, waitingFor, tool, profile }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            pid = try c.decode(Int32.self, forKey: .pid)
            name = try c.decode(String.self, forKey: .name)
            since = try c.decode(Date.self, forKey: .since)
            elapsedSeconds = try c.decode(Int.self, forKey: .elapsedSeconds)
            waitingFor = try c.decodeIfPresent(String.self, forKey: .waitingFor)
            tool = try c.decodeIfPresent(AgentKind.self, forKey: .tool) ?? .claudeCode
            profile = try c.decodeIfPresent(String.self, forKey: .profile)
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(pid, forKey: .pid)
            try c.encode(name, forKey: .name)
            try c.encode(since, forKey: .since)
            try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
            try c.encode(waitingFor, forKey: .waitingFor)
            try c.encode(tool, forKey: .tool)
            try c.encode(profile, forKey: .profile)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schema, app, generatedAt, dryRun, work, lidAwake, idleSleep, shutdown, manualHold, display, power, sessions, waiting
    }

    /// `manualHold` and `display` are optional on the wire: a report from an older app lacks them.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(Int.self, forKey: .schema)
        app = try c.decode(AppPresence.self, forKey: .app)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        dryRun = try c.decodeIfPresent(Bool.self, forKey: .dryRun)
        work = try c.decode(Work.self, forKey: .work)
        lidAwake = try c.decodeIfPresent(LidAwake.self, forKey: .lidAwake)
        idleSleep = try c.decodeIfPresent(IdleSleep.self, forKey: .idleSleep)
        shutdown = try c.decodeIfPresent(Shutdown.self, forKey: .shutdown)
        manualHold = try c.decodeIfPresent(ManualHoldReport.self, forKey: .manualHold)
        display = try c.decodeIfPresent(Display.self, forKey: .display)
        power = try c.decodeIfPresent(PowerReadings.self, forKey: .power)
        sessions = try c.decode([Session].self, forKey: .sessions)
        waiting = try c.decode([Waiting].self, forKey: .waiting)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schema, forKey: .schema)
        try c.encode(app, forKey: .app)
        try c.encode(generatedAt, forKey: .generatedAt)
        try c.encode(dryRun, forKey: .dryRun)
        try c.encode(work, forKey: .work)
        try c.encode(lidAwake, forKey: .lidAwake)
        try c.encode(idleSleep, forKey: .idleSleep)
        try c.encode(shutdown, forKey: .shutdown)
        try c.encode(manualHold, forKey: .manualHold)
        try c.encode(display, forKey: .display)
        try c.encode(power.map(NullablePower.init), forKey: .power)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(waiting, forKey: .waiting)
    }

    /// Keeps `batteryPercent: null` explicit inside the power object.
    private struct NullablePower: Encodable {
        let value: PowerReadings
        init(_ value: PowerReadings) { self.value = value }

        private enum CodingKeys: String, CodingKey {
            case onBattery, batteryPercent, thermal, lidClosed, sleepDisabled, batteryUnreadable, externalDisplayConnected
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(value.onBattery, forKey: .onBattery)
            try c.encode(value.batteryPercent, forKey: .batteryPercent)
            try c.encode(value.thermal, forKey: .thermal)
            try c.encode(value.lidClosed, forKey: .lidClosed)
            try c.encode(value.sleepDisabled, forKey: .sleepDisabled)
            try c.encode(value.batteryUnreadable, forKey: .batteryUnreadable)
            try c.encode(value.externalDisplayConnected, forKey: .externalDisplayConnected)
        }
    }

    /// The app passes its policy state, settings and readings; the CLI without the app passes nil
    /// for them and `.notRunning`.
    public init(
        app: AppPresence, snapshot: Snapshot, now: Date, settings: Settings = .defaults,
        policy: PolicyState? = nil, power: PowerReadings? = nil, dryRun: Bool? = nil,
        pendingShutdown: ShutdownPending? = nil, sleepDisabledProblem: SleepDisabledProblem? = nil,
        automationPermission: AppleEventPermission = .granted
    ) {
        func elapsed(_ since: Date) -> Int { max(0, Int(now.timeIntervalSince(since).rounded(.down))) }

        schema = Self.schemaVersion
        self.app = app
        generatedAt = now
        self.dryRun = dryRun
        work = Work(
            present: WorkRule.isWorkPresent(snapshot.summary, now: now, waitingPatience: settings.waitingPatience),
            agentCount: snapshot.agentCount,
            sessionCount: snapshot.workingSessions.count,
            waitingCount: snapshot.waitingSessions.count,
            uncertainCount: snapshot.uncertainCount,
            scanFailed: snapshot.scanFailed,
            waitingHoldSeconds: WaitingHold.secondsLeft(snapshot.summary, now: now, waitingPatience: settings.waitingPatience))
        if let policy {
            lidAwake = LidAwake(
                enabled: policy.lidAwake.switchIsOn, scope: settings.lidAwakeScope,
                state: policy.lidAwake.code, detail: policy.lidAwake.detail, problem: sleepDisabledProblem?.text,
                capHours: settings.lidHoldCapHours)
            // Held for the manual hold alone: say so, rather than "agents at work".
            let heldByHand = policy.idleAwake == .holding && !work.present
                && ManualHoldDisplay(policy.manualHold, now: now) != nil
            idleSleep = IdleSleep(
                setting: settings.keepAwakeWhileWorking, state: policy.idleAwake.code,
                prevented: policy.idleAwake == .holding,
                detail: heldByHand ? L10n.current.manualHoldPreventsSleepLine : policy.idleAwake.detail)
            let display = ShutdownDisplay(policy.shutdown, now: now)
            var grace: Int?
            switch policy.shutdown {
            case .disarmed: grace = nil
            case .armed(let g, _, _), .countdown(let g, _): grace = Int(g.rounded())
            }
            var secondsLeft: Int?
            if case .countdown(let left) = display { secondsLeft = left }
            let action = settings.endAction
            let willSleep = action.willSleep(automation: automationPermission, dryRun: dryRun == true)
            let worded = action.worded(willSleep: willSleep)
            let detail = WaitingHold.shutdownDetail(
                policy.shutdown, agentCount: work.agentCount, secondsLeft: work.waitingHoldSeconds, action: worded)
                ?? display.detail(for: worded)
            shutdown = Shutdown(
                state: display.code, detail: detail, graceSeconds: grace, secondsLeft: secondsLeft, endAction: action,
                willSleep: willSleep)
            if let pending = pendingShutdown, policy.shutdown == .disarmed {
                shutdown?.detail = pending.detail(now: now)
                shutdown?.pendingFallback = Shutdown.PendingFallback(pid: pending.helper?.pid, firedAt: pending.firedAt)
            }
            let hold = ManualHoldDisplay(policy.manualHold, now: now)
            manualHold = ManualHoldReport(
                active: hold != nil, endsAt: hold?.endsAt, secondsLeft: hold?.secondsLeft,
                detail: hold?.detail ?? L10n.current.manualHoldOff)
            self.display = Display(setting: settings.keepDisplayOn, held: policy.displayAssertionHeld)
        } else {
            lidAwake = nil
            idleSleep = nil
            shutdown = nil
            manualHold = nil
            self.display = nil
        }
        self.power = power
        sessions = snapshot.workingSessions.sorted(by: Self.longestFirst).map { s in
            Session(
                id: s.id, pid: s.pid, name: s.name, status: s.status, since: s.since,
                elapsedSeconds: elapsed(s.since), cwd: s.cwd, backgroundShells: s.backgroundShellCount,
                activeShells: s.activeShellCount, idleShells: s.idleShellCount,
                children: s.children.sorted(by: Self.longestFirst).map { c in
                    Child(id: c.id, name: c.name, kind: c.kind, phase: c.phase, since: c.since, elapsedSeconds: elapsed(c.since))
                },
                suspended: s.suspended, tool: s.kind, source: s.source, profile: s.profile)
        }
        waiting = snapshot.waitingSessions.sorted(by: Self.longestFirst).map { s in
            Waiting(
                id: s.id, pid: s.pid, name: s.name, since: s.since, elapsedSeconds: elapsed(s.since), waitingFor: s.waitingFor,
                tool: s.kind, profile: s.profile)
        }
    }

    static func longestFirst(_ a: AgentSession, _ b: AgentSession) -> Bool {
        a.since != b.since ? a.since < b.since : a.id < b.id
    }

    static func longestFirst(_ a: AgentChild, _ b: AgentChild) -> Bool {
        a.since != b.since ? a.since < b.since : a.id < b.id
    }
}
