import Foundation

/// Which template symbol the menu-bar item shows.
public enum BarSymbol: String, Equatable, Sendable {
    case idle
    case working
    case shutdownArmed
    case heldAwake
}

/// Menu-bar item: a symbol, and the agent count next to it while agents work.
public struct BarItemState: Equatable, Sendable {
    public var symbol: BarSymbol
    /// nil when nobody works.
    public var count: Int?

    public init(symbol: BarSymbol, count: Int?) {
        self.symbol = symbol
        self.count = count
    }

    /// Priority: shutdown armed or counting, then held awake, then working, then idle.
    public init(agentCount: Int, lidAwake: LidAwakeState, shutdown: ShutdownState) {
        if shutdown.isArmedOrCounting {
            symbol = .shutdownArmed
        } else if lidAwake == .holding {
            symbol = .heldAwake
        } else if agentCount > 0 {
            symbol = .working
        } else {
            symbol = .idle
        }
        count = agentCount > 0 ? agentCount : nil
    }
}

/// Everything the popover, the bar item and the countdown panel draw. Plain value, no I/O.
/// Elapsed times are computed by the views from `since` (they tick every second).
public struct PopoverState: Equatable, Sendable {
    public struct ChildRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var kind: ChildKind
        public var phase: String?
        public var since: Date

        public init(id: String, name: String, kind: ChildKind, phase: String? = nil, since: Date) {
            self.id = id
            self.name = name
            self.kind = kind
            self.phase = phase
            self.since = since
        }
    }

    public struct SessionRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var since: Date
        /// Longest-running first, already truncated.
        public var children: [ChildRow]
        /// Children not shown; > 0 means a "+ N autres" row.
        public var hiddenChildCount: Int
        public var backgroundShellCount: Int
        /// The process is stopped (SIGSTOP): shown as "suspendue".
        public var suspended: Bool
        /// Background shells ignored for the holds (no CPU for a long while).
        public var idleShellCount: Int
        /// The session's own status: an idle or unknown one is working through its children or shells.
        public var status: SessionStatus

        public init(
            id: String, name: String, since: Date, children: [ChildRow] = [], hiddenChildCount: Int = 0,
            backgroundShellCount: Int = 0, suspended: Bool = false, idleShellCount: Int = 0,
            status: SessionStatus = .busy
        ) {
            self.status = status
            self.suspended = suspended
            self.idleShellCount = idleShellCount
            self.id = id
            self.name = name
            self.since = since
            self.children = children
            self.hiddenChildCount = hiddenChildCount
            self.backgroundShellCount = backgroundShellCount
        }

        /// The small line under the session name, nil when there is nothing to say.
        public var note: String? {
            var parts: [String] = []
            if suspended { parts.append(Self.suspendedLabel) }
            if let shells = Self.backgroundShellsLabel(activeShellCount) { parts.append(shells) }
            if let idle = Self.idleShellsLabel(idleShellCount) { parts.append(idle) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        /// Background shells that count as activity; with `idleShellCount` they make up
        /// `backgroundShellCount`, so the note never counts a shell twice (as the CLI).
        public var activeShellCount: Int { max(0, backgroundShellCount - idleShellCount) }

        /// Idle or unknown, no subagent, background shells only: since the session went idle, not
        /// since work began, so VoiceOver says "inactive depuis".
        var worksThroughShellsOnly: Bool {
            (status == .idle || status == .unknown) && children.isEmpty && hiddenChildCount == 0 && backgroundShellCount > 0
        }

        /// VoiceOver label of the row: "nom, note, au travail depuis 12 min", or for a session
        /// working through background shells only "nom, inactive depuis 12 min, 2 commandes en
        /// arrière-plan".
        public func accessibilityLabel(now: Date) -> String {
            let elapsed = ElapsedFormatter.string(from: since, to: now)
            guard worksThroughShellsOnly else {
                return "\(name), \(note.map { "\($0), " } ?? "")au travail depuis \(elapsed)"
            }
            var parts = [name]
            if suspended { parts.append(Self.suspendedLabel) }
            parts.append("inactive depuis \(elapsed)")
            if let shells = Self.backgroundShellsLabel(activeShellCount) { parts.append(shells) }
            if let idle = Self.idleShellsLabel(idleShellCount) { parts.append(idle) }
            return parts.joined(separator: ", ")
        }

        public static let suspendedLabel = "suspendue"

        /// "1 commande en arrière-plan", nil for none.
        public static func backgroundShellsLabel(_ count: Int) -> String? {
            count < 1 ? nil : "\(count) \(Wording.plural(count, "commande")) en arrière-plan"
        }

        /// "1 commande inactive (ignorée pour la veille)", nil for none.
        public static func idleShellsLabel(_ count: Int) -> String? {
            switch count {
            case ..<1: nil
            case 1: "1 commande inactive (ignorée pour la veille)"
            default: "\(count) commandes inactives (ignorées pour la veille)"
            }
        }

        /// "+ 4 autres", nil when nothing is hidden.
        public var hiddenChildrenLabel: String? {
            hiddenChildCount > 0 ? "+ \(hiddenChildCount) \(hiddenChildCount == 1 ? "autre" : "autres")" : nil
        }
    }

    public struct WaitingRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var since: Date

        public init(id: String, name: String, since: Date) {
            self.id = id
            self.name = name
            self.since = since
        }

        public static let detail = "attend une réponse"
    }

    public var agentCount: Int
    /// Longest-running first.
    public var sessions: [SessionRow]
    public var waiting: [WaitingRow]
    public var lidAwake: LidAwakeState
    public var lidAwakeScope: LidAwakeScope
    public var shutdown: ShutdownDisplay
    public var power: PowerReadings
    public var launchAtLogin: Bool
    public var dryRun: Bool
    public var bar: BarItemState
    /// "veille dans N s si le Mac est encore allumé" while a fired shutdown's follow-up is
    /// pending; the row then offers `Wording.cancel`.
    public var pendingShutdownDetail: String?
    /// Under the shutdown switch while it is on and the Automation consent is missing or refused.
    public var automationConsentLine: String?
    /// In the footer while the idle-sleep assertion is held (correction D).
    public var idleSleepLine: String?
    /// The footer menu's "Empêcher la veille pendant le travail" toggle.
    public var keepAwakeWhileWorking: Bool
    /// `StuckAwake`: the lid row says the Mac cannot sleep and offers the reset prompt.
    public var sleepDisabledStuck: Bool
    /// Seconds until the last waiting session stops counting as work, nil when none counts
    /// (see `WaitingHold`).
    public var waitingHoldSeconds: Int?
    /// Shown above the footer when the control socket could not be opened (the app keeps running
    /// without it); nil when it answers.
    public var controlSocketProblem: String?

    /// The line shown when the control socket could not be opened.
    public static let controlSocketUnavailable =
        "Commande agentwake indisponible : le socket de contrôle n’a pas pu être ouvert. Relancez AgentWake."

    public init(
        agentCount: Int, sessions: [SessionRow], waiting: [WaitingRow], lidAwake: LidAwakeState,
        lidAwakeScope: LidAwakeScope, shutdown: ShutdownDisplay, power: PowerReadings,
        launchAtLogin: Bool, dryRun: Bool, bar: BarItemState, pendingShutdownDetail: String? = nil,
        automationConsentLine: String? = nil, idleSleepLine: String? = nil, keepAwakeWhileWorking: Bool = true,
        sleepDisabledStuck: Bool = false, controlSocketProblem: String? = nil, waitingHoldSeconds: Int? = nil
    ) {
        self.waitingHoldSeconds = waitingHoldSeconds
        self.sleepDisabledStuck = sleepDisabledStuck
        self.controlSocketProblem = controlSocketProblem
        self.idleSleepLine = idleSleepLine
        self.keepAwakeWhileWorking = keepAwakeWhileWorking
        self.pendingShutdownDetail = pendingShutdownDetail
        self.automationConsentLine = automationConsentLine
        self.agentCount = agentCount
        self.sessions = sessions
        self.waiting = waiting
        self.lidAwake = lidAwake
        self.lidAwakeScope = lidAwakeScope
        self.shutdown = shutdown
        self.power = power
        self.launchAtLogin = launchAtLogin
        self.dryRun = dryRun
        self.bar = bar
    }

    /// Built by the app every tick from the latest snapshot and policy state.
    public init(
        snapshot: Snapshot, policy: PolicyState, settings: Settings, power: PowerReadings, now: Date,
        launchAtLogin: Bool, dryRun: Bool, pendingShutdown: ShutdownPending? = nil,
        automationPermission: AppleEventPermission = .unknown, privilege: PrivilegeStatus = .installed,
        ownsSleepDisabled: Bool = false, controlSocketProblem: String? = nil
    ) {
        let agentCount = snapshot.agentCount
        self.init(
            agentCount: agentCount,
            sessions: snapshot.workingSessions.sorted(by: StatusReport.longestFirst).map(Self.row(for:)),
            waiting: snapshot.waitingSessions.sorted(by: StatusReport.longestFirst).map {
                WaitingRow(id: $0.id, name: $0.name, since: $0.since)
            },
            lidAwake: policy.lidAwake,
            lidAwakeScope: settings.lidAwakeScope,
            shutdown: ShutdownDisplay(policy.shutdown, now: now),
            power: power,
            launchAtLogin: launchAtLogin,
            dryRun: dryRun,
            bar: BarItemState(agentCount: agentCount, lidAwake: policy.lidAwake, shutdown: policy.shutdown),
            pendingShutdownDetail: policy.shutdown == .disarmed && pendingShutdown?.helper != nil
                ? pendingShutdown?.detail(now: now) : nil,
            automationConsentLine: policy.shutdown == .disarmed || dryRun
                ? nil : Self.consentLine(automationPermission),
            idleSleepLine: policy.idleAwake == .holding ? IdleAwakeState.preventedLine : nil,
            keepAwakeWhileWorking: settings.keepAwakeWhileWorking,
            sleepDisabledStuck: StuckAwake.isStuck(
                privilege: privilege, ownsSleepDisabled: ownsSleepDisabled, sleepDisabled: power.sleepDisabled),
            controlSocketProblem: controlSocketProblem,
            waitingHoldSeconds: WaitingHold.secondsLeft(snapshot.summary, now: now, waitingPatience: settings.waitingPatience))
        if let detail = WaitingHold.shutdownDetail(policy.shutdown, agentCount: agentCount, secondsLeft: waitingHoldSeconds) {
            waitingHoldShutdownDetail = detail
        }
    }

    static func consentLine(_ permission: AppleEventPermission) -> String? {
        switch permission {
        case .wouldPrompt: AutomationConsent.requestedWarning
        case .denied: AutomationConsent.deniedWarning
        case .granted, .unknown: nil
        }
    }

    /// More than `Tunables.maxChildrenBeforeTruncation` children: keep the
    /// `childrenShownWhenTruncated` longest-running and count the rest.
    static func row(for session: AgentSession) -> SessionRow {
        let sorted = session.children.sorted(by: StatusReport.longestFirst)
        let shown = sorted.count > Tunables.maxChildrenBeforeTruncation
            ? Array(sorted.prefix(Tunables.childrenShownWhenTruncated)) : sorted
        return SessionRow(
            id: session.id, name: session.name, since: session.since,
            children: shown.map { ChildRow(id: $0.id, name: $0.name, kind: $0.kind, phase: $0.phase, since: $0.since) },
            hiddenChildCount: sorted.count - shown.count,
            backgroundShellCount: session.backgroundShellCount,
            suspended: session.suspended,
            idleShellCount: session.idleShellCount,
            status: session.status)
    }

    /// Status line at the top: "3 agents au travail", "1 agent au travail", "Personne au travail",
    /// or "Personne au travail · 1 session en attente (encore 7 min)" while waiting sessions alone
    /// hold the work present.
    public var headline: String {
        switch agentCount {
        case 0:
            if let left = waitingHoldSeconds, !waiting.isEmpty {
                WaitingHold.headline(waitingSessions: waiting.count, secondsLeft: left)
            } else {
                "Personne au travail"
            }
        default: "\(agentCount) \(Wording.plural(agentCount, "agent")) au travail"
        }
    }

    /// Set while armed and held only by waiting sessions (`WaitingHold.shutdownDetail`).
    public var waitingHoldShutdownDetail: String?

    /// Line under the shutdown switch: the waiting-hold variant when set, else the state's detail.
    public var shutdownDetail: String { waitingHoldShutdownDetail ?? shutdown.detail }

    public var isEmpty: Bool { sessions.isEmpty && waiting.isEmpty }

    /// Line under the lid switch: the state's detail, plus "en permanence" while a scope of
    /// `always` is what holds the Mac awake; `StuckAwake.line` whatever the switch says when stuck.
    public var lidAwakeDetail: String {
        if sleepDisabledStuck { return StuckAwake.line }
        return lidAwake == .holding && lidAwakeScope == .always ? "\(lidAwake.detail) · en permanence" : lidAwake.detail
    }

    /// Seconds left when the countdown panel must be on screen, nil otherwise.
    public var countdownSecondsLeft: Int? {
        if case .countdown(let left) = shutdown { return left }
        return nil
    }
}

/// French labels shared by the popover and the CLI.
public enum Wording {
    public static let shutdownSwitchTitle = "Éteindre le Mac quand tout est fini"
    public static let lidAwakeSwitchTitle = "Rester éveillé capot fermé"
    public static let launchAtLogin = "Lancer au démarrage"
    public static let keepAwakeWhileWorking = "Empêcher la veille pendant le travail"
    public static let quit = "Quitter"
    public static let cancel = "Annuler"
    public static let agentsSection = "AU TRAVAIL"
    public static let waitingSection = "EN ATTENTE"
    public static let switchesSection = "INTERRUPTEURS"
    public static let dryRunBadge = "SIMULATION"

    /// French plural of a regular noun: singular for 0 and 1, `plural` (default `singular + "s"`)
    /// from 2. Shared by every count shown to the owner.
    public static func plural(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        abs(count) <= 1 ? singular : (plural ?? singular + "s")
    }
}
