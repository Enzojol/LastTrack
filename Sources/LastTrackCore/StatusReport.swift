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
///                "state": "off" | "needsPermission" | "ready" | "holding" | "releasedBattery" | "releasedThermal",
///                "detail": "on", "problem": null | "..."} | null,
///   "idleSleep": {"setting": true, "state": "off" | "ready" | "holding" | "releasedBattery" | "releasedThermal",
///                 "prevented": true, "detail": "idle sleep prevented: agents at work"} | null,
///   "shutdown": {"state": "disarmed" | "waitingForAgent" | "armed" | "countdown",
///                "detail": "armed, shuts down 2 min after the last agent",
///                "graceSeconds": 120 | null, "secondsLeft": 43 | null,
///                "pendingFallback": {"pid": 4242 | null, "firedAt": "..."} | null} | null,
///   "power": {"onBattery": false, "batteryPercent": 82 | null,
///             "thermal": "nominal" | "fair" | "serious" | "critical",
///             "lidClosed": false, "sleepDisabled": true, "batteryUnreadable": false} | null,
///   "sessions": [{"id": "...", "pid": 11773, "name": "...", "status": "busy" | "idle" | "waiting" | "unknown",
///                 "since": "...", "elapsedSeconds": 3840, "cwd": "/Users/...", "backgroundShells": 0,
///                 "activeShells": 0, "idleShells": 0, "suspended": false,
///                 "children": [{"id": "...", "name": "...", "kind": "agent" | "workflow",
///                               "phase": "Build" | null, "since": "...", "elapsedSeconds": 600}]}],
///   "waiting": [{"id": "...", "pid": 3220, "name": "...", "since": "...", "elapsedSeconds": 120,
///                "waitingFor": "input needed" | null}]
/// }
/// ```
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
    public var power: PowerReadings?
    public var sessions: [Session]
    public var waiting: [Waiting]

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

        public init(enabled: Bool, scope: LidAwakeScope, state: String, detail: String, problem: String? = nil) {
            self.enabled = enabled
            self.scope = scope
            self.state = state
            self.detail = detail
            self.problem = problem
        }

        private enum CodingKeys: String, CodingKey { case enabled, scope, state, detail, problem }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(enabled, forKey: .enabled)
            try c.encode(scope, forKey: .scope)
            try c.encode(state, forKey: .state)
            try c.encode(detail, forKey: .detail)
            try c.encode(problem, forKey: .problem)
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

        public init(state: String, detail: String, graceSeconds: Int?, secondsLeft: Int?, pendingFallback: PendingFallback? = nil) {
            self.state = state
            self.detail = detail
            self.graceSeconds = graceSeconds
            self.secondsLeft = secondsLeft
            self.pendingFallback = pendingFallback
        }

        private enum CodingKeys: String, CodingKey { case state, detail, graceSeconds, secondsLeft, pendingFallback }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(state, forKey: .state)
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
    }

    public struct Waiting: Codable, Equatable, Sendable {
        public var id: String
        public var pid: Int32
        public var name: String
        public var since: Date
        public var elapsedSeconds: Int
        public var waitingFor: String?

        private enum CodingKeys: String, CodingKey { case id, pid, name, since, elapsedSeconds, waitingFor }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(pid, forKey: .pid)
            try c.encode(name, forKey: .name)
            try c.encode(since, forKey: .since)
            try c.encode(elapsedSeconds, forKey: .elapsedSeconds)
            try c.encode(waitingFor, forKey: .waitingFor)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schema, app, generatedAt, dryRun, work, lidAwake, idleSleep, shutdown, power, sessions, waiting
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
        try c.encode(power.map(NullablePower.init), forKey: .power)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(waiting, forKey: .waiting)
    }

    /// Keeps `batteryPercent: null` explicit inside the power object.
    private struct NullablePower: Encodable {
        let value: PowerReadings
        init(_ value: PowerReadings) { self.value = value }

        private enum CodingKeys: String, CodingKey {
            case onBattery, batteryPercent, thermal, lidClosed, sleepDisabled, batteryUnreadable
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(value.onBattery, forKey: .onBattery)
            try c.encode(value.batteryPercent, forKey: .batteryPercent)
            try c.encode(value.thermal, forKey: .thermal)
            try c.encode(value.lidClosed, forKey: .lidClosed)
            try c.encode(value.sleepDisabled, forKey: .sleepDisabled)
            try c.encode(value.batteryUnreadable, forKey: .batteryUnreadable)
        }
    }

    /// The app passes its policy state, settings and readings; the CLI without the app passes nil
    /// for them and `.notRunning`.
    public init(
        app: AppPresence, snapshot: Snapshot, now: Date, settings: Settings = .defaults,
        policy: PolicyState? = nil, power: PowerReadings? = nil, dryRun: Bool? = nil,
        pendingShutdown: ShutdownPending? = nil, sleepDisabledProblem: SleepDisabledProblem? = nil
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
                state: policy.lidAwake.code, detail: policy.lidAwake.detail, problem: sleepDisabledProblem?.text)
            idleSleep = IdleSleep(
                setting: settings.keepAwakeWhileWorking, state: policy.idleAwake.code,
                prevented: policy.idleAwake == .holding, detail: policy.idleAwake.detail)
            let display = ShutdownDisplay(policy.shutdown, now: now)
            var grace: Int?
            switch policy.shutdown {
            case .disarmed: grace = nil
            case .armed(let g, _, _), .countdown(let g, _): grace = Int(g.rounded())
            }
            var secondsLeft: Int?
            if case .countdown(let left) = display { secondsLeft = left }
            let detail = WaitingHold.shutdownDetail(
                policy.shutdown, agentCount: work.agentCount, secondsLeft: work.waitingHoldSeconds) ?? display.detail
            shutdown = Shutdown(state: display.code, detail: detail, graceSeconds: grace, secondsLeft: secondsLeft)
            if let pending = pendingShutdown, policy.shutdown == .disarmed {
                shutdown?.detail = pending.detail(now: now)
                shutdown?.pendingFallback = Shutdown.PendingFallback(pid: pending.helper?.pid, firedAt: pending.firedAt)
            }
        } else {
            lidAwake = nil
            idleSleep = nil
            shutdown = nil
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
                suspended: s.suspended)
        }
        waiting = snapshot.waitingSessions.sorted(by: Self.longestFirst).map { s in
            Waiting(id: s.id, pid: s.pid, name: s.name, since: s.since, elapsedSeconds: elapsed(s.since), waitingFor: s.waitingFor)
        }
    }

    static func longestFirst(_ a: AgentSession, _ b: AgentSession) -> Bool {
        a.since != b.since ? a.since < b.since : a.id < b.id
    }

    static func longestFirst(_ a: AgentChild, _ b: AgentChild) -> Bool {
        a.since != b.since ? a.since < b.since : a.id < b.id
    }
}
