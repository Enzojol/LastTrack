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
        /// Children not shown; > 0 means a "+ N more" row.
        public var hiddenChildCount: Int
        public var backgroundShellCount: Int
        /// The process is stopped (SIGSTOP): shown as "suspended".
        public var suspended: Bool
        /// Background shells ignored for the holds (no CPU for a long while).
        public var idleShellCount: Int
        /// The session's own status: an idle or unknown one is working through its children or shells.
        public var status: SessionStatus
        /// The process a click starts from to bring the owning application to the front
        /// (`ApplicationActivating`).
        public var pid: Int32
        /// The project folder, for the row's tooltip; empty when unknown.
        public var cwd: String
        /// The tool, shown on the row when `PopoverState.showsToolBadges`.
        public var kind: AgentKind
        /// Watched by its process only: the row says so.
        public var source: SessionSource
        /// The Claude Code folder's name, shown when `PopoverState.showsProfiles`.
        public var profile: String?

        public init(
            id: String, name: String, since: Date, children: [ChildRow] = [], hiddenChildCount: Int = 0,
            backgroundShellCount: Int = 0, suspended: Bool = false, idleShellCount: Int = 0,
            status: SessionStatus = .busy, pid: Int32 = 0, cwd: String = "", kind: AgentKind = .claudeCode,
            source: SessionSource = .sessionFile, profile: String? = nil
        ) {
            self.pid = pid
            self.cwd = cwd
            self.kind = kind
            self.source = source
            self.profile = profile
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
        /// since work began, so VoiceOver says "idle for".
        var worksThroughShellsOnly: Bool {
            (status == .idle || status == .unknown) && children.isEmpty && hiddenChildCount == 0 && backgroundShellCount > 0
        }

        /// VoiceOver label of the row: "name, note, working for 12 min", or for a session working
        /// through background shells only "name, idle for 12 min, 2 background commands".
        public func accessibilityLabel(now: Date) -> String {
            let elapsed = ElapsedFormatter.string(from: since, to: now)
            guard worksThroughShellsOnly else {
                return [name, note, L10n.current.workingFor(elapsed)].compactMap { $0 }.joined(separator: ", ")
            }
            var parts = [name]
            if suspended { parts.append(Self.suspendedLabel) }
            parts.append(L10n.current.idleFor(elapsed))
            if let shells = Self.backgroundShellsLabel(activeShellCount) { parts.append(shells) }
            if let idle = Self.idleShellsLabel(idleShellCount) { parts.append(idle) }
            return parts.joined(separator: ", ")
        }

        public static var suspendedLabel: String { L10n.current.suspended }

        /// "1 background command", nil for none.
        public static func backgroundShellsLabel(_ count: Int) -> String? {
            count < 1 ? nil : L10n.current.backgroundCommands(count)
        }

        /// "1 idle command (ignored for sleep)", nil for none.
        public static func idleShellsLabel(_ count: Int) -> String? {
            count < 1 ? nil : L10n.current.idleCommands(count)
        }

        /// "+ 4 more", nil when nothing is hidden.
        public var hiddenChildrenLabel: String? {
            hiddenChildCount > 0 ? L10n.current.moreChildren(hiddenChildCount) : nil
        }
    }

    public struct WaitingRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var since: Date
        /// As in `SessionRow`.
        public var pid: Int32
        public var cwd: String
        public var kind: AgentKind
        public var profile: String?

        public init(
            id: String, name: String, since: Date, pid: Int32 = 0, cwd: String = "", kind: AgentKind = .claudeCode,
            profile: String? = nil
        ) {
            self.id = id
            self.name = name
            self.since = since
            self.pid = pid
            self.cwd = cwd
            self.kind = kind
            self.profile = profile
        }

        /// "waiting for you"
        public static var detail: String { L10n.current.waitingForYou }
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
    /// "Open at Login" was just refused: this copy cannot be a stable login item.
    public var loginItemRefused: Bool
    public var dryRun: Bool
    public var bar: BarItemState
    /// Seconds before a fired shutdown's follow-up puts the Mac to sleep, while it is pending;
    /// nil otherwise. The row then offers "Cancel".
    public var pendingSleepSecondsLeft: Int?
    /// That follow-up's tier 1 could not reset SleepDisabled.
    public var pendingSleepResetFailed: Bool
    /// The Automation consent, while the shutdown switch is on and it is not granted
    /// (`.wouldPrompt`, `.denied` or `.unknown`); nil otherwise.
    public var automationConsentIssue: AppleEventPermission?
    /// The shutdown cannot go out for want of the Automation consent and falls back to a sleep
    /// (`EndAction.shutdownFallsBackToSleep`).
    public var shutdownFallsBackToSleep: Bool
    /// The end action will be a sleep (`EndAction.willSleep`): every text about what happens when
    /// the agents are done says sleep, not shutdown.
    public var endActionWillSleep: Bool { endAction == .sleep || shutdownFallsBackToSleep }
    /// The last attempt to install the permission failed (not cancelled): a line under the
    /// lid-closed switch says why. Cleared by the next attempt.
    public var privilegeInstallProblem: PrivilegeInstallProblem?
    /// The sudoers rule of an earlier version, which also granted a shutdown, is still in place: a
    /// line under the lid-closed switch asks for the permission to be reinstalled.
    public var olderRuleGrantsShutdown: Bool
    /// The idle-sleep assertion is held (correction D): the footer says so.
    public var idleSleepPrevented: Bool
    /// The footer menu's "Prevent Sleep While Agents Work" toggle.
    public var keepAwakeWhileWorking: Bool
    /// `StuckAwake`: the lid row says the Mac cannot sleep and offers the reset prompt.
    public var sleepDisabledStuck: Bool
    /// Seconds until the last waiting session stops counting as work, nil when none counts
    /// (see `WaitingHold`).
    public var waitingHoldSeconds: Int?
    /// The control socket could not be opened (the app keeps running without it): a line above
    /// the footer says so.
    public var controlSocketUnavailable: Bool
    /// Armed and held only by waiting sessions: the grace, for `shutdownDetail`. Nil otherwise.
    public var waitingHoldGrace: TimeInterval?
    /// `Settings.endAction`: the selector beside the switch, the switch's title and its lines.
    public var endAction: EndAction
    /// A countdown runs: the selector cannot move.
    public var endActionLocked: Bool
    /// The manual hold while active: its own badge with the time left. Nil otherwise.
    public var manualHold: ManualHoldDisplay?
    /// Notifications are off and the hint was not dismissed: one quiet line offers to turn them on.
    public var showsNotificationHint: Bool
    /// More than one tool among the rows: each row carries its tool.
    public var showsToolBadges: Bool
    /// Rows from more than one Claude Code folder: each row carries its profile.
    public var showsProfiles: Bool
    /// The display assertion is held (`Settings.keepDisplayOn`).
    public var displayHeld: Bool
    /// Live sessions whose state cannot be told (`Snapshot.uncertainCount`): a line on the panel
    /// says they keep nothing awake and hold the end action off.
    public var uncertainCount: Int

    /// The line shown when the control socket could not be opened.
    public static var controlSocketUnavailableLine: String { L10n.current.controlSocketUnavailable }

    public init(
        agentCount: Int, sessions: [SessionRow], waiting: [WaitingRow], lidAwake: LidAwakeState,
        lidAwakeScope: LidAwakeScope, shutdown: ShutdownDisplay, power: PowerReadings,
        launchAtLogin: Bool, dryRun: Bool, bar: BarItemState, pendingSleepSecondsLeft: Int? = nil,
        pendingSleepResetFailed: Bool = false, automationConsentIssue: AppleEventPermission? = nil,
        privilegeInstallProblem: PrivilegeInstallProblem? = nil, olderRuleGrantsShutdown: Bool = false,
        idleSleepPrevented: Bool = false, keepAwakeWhileWorking: Bool = true, sleepDisabledStuck: Bool = false,
        controlSocketUnavailable: Bool = false, waitingHoldSeconds: Int? = nil, waitingHoldGrace: TimeInterval? = nil,
        endAction: EndAction = .shutdown, endActionLocked: Bool = false, manualHold: ManualHoldDisplay? = nil,
        showsNotificationHint: Bool = false, showsToolBadges: Bool = false, showsProfiles: Bool = false,
        displayHeld: Bool = false, uncertainCount: Int = 0, loginItemRefused: Bool = false,
        shutdownFallsBackToSleep: Bool = false
    ) {
        self.shutdownFallsBackToSleep = shutdownFallsBackToSleep
        self.loginItemRefused = loginItemRefused
        self.uncertainCount = uncertainCount
        self.endAction = endAction
        self.endActionLocked = endActionLocked
        self.manualHold = manualHold
        self.showsNotificationHint = showsNotificationHint
        self.showsToolBadges = showsToolBadges
        self.showsProfiles = showsProfiles
        self.displayHeld = displayHeld
        self.waitingHoldSeconds = waitingHoldSeconds
        self.waitingHoldGrace = waitingHoldGrace
        self.sleepDisabledStuck = sleepDisabledStuck
        self.controlSocketUnavailable = controlSocketUnavailable
        self.idleSleepPrevented = idleSleepPrevented
        self.keepAwakeWhileWorking = keepAwakeWhileWorking
        self.pendingSleepSecondsLeft = pendingSleepSecondsLeft
        self.pendingSleepResetFailed = pendingSleepResetFailed
        self.automationConsentIssue = automationConsentIssue
        self.privilegeInstallProblem = privilegeInstallProblem
        self.olderRuleGrantsShutdown = olderRuleGrantsShutdown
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
        automationPermission: AppleEventPermission = .granted, privilege: PrivilegeStatus = .installed,
        ownsSleepDisabled: Bool = false, controlSocketUnavailable: Bool = false,
        privilegeInstallProblem: PrivilegeInstallProblem? = nil, olderRuleGrantsShutdown: Bool = false,
        loginItemRefused: Bool = false
    ) {
        let agentCount = snapshot.agentCount
        let pending = policy.shutdown == .disarmed && pendingShutdown?.helper != nil ? pendingShutdown : nil
        let waitingHoldSeconds = WaitingHold.secondsLeft(snapshot.summary, now: now, waitingPatience: settings.waitingPatience)
        self.init(
            agentCount: agentCount,
            sessions: snapshot.workingSessions.sorted(by: StatusReport.longestFirst).map(Self.row(for:)),
            waiting: snapshot.waitingSessions.sorted(by: StatusReport.longestFirst).map {
                WaitingRow(id: $0.id, name: $0.name, since: $0.since, pid: $0.pid, cwd: $0.cwd, kind: $0.kind, profile: $0.profile)
            },
            lidAwake: policy.lidAwake,
            lidAwakeScope: settings.lidAwakeScope,
            shutdown: ShutdownDisplay(policy.shutdown, now: now),
            power: power,
            launchAtLogin: launchAtLogin,
            dryRun: dryRun,
            bar: BarItemState(agentCount: agentCount, lidAwake: policy.lidAwake, shutdown: policy.shutdown),
            pendingSleepSecondsLeft: pending?.secondsLeft(now: now),
            pendingSleepResetFailed: pending?.sleepDisabledResetFailed ?? false,
            automationConsentIssue: policy.shutdown == .disarmed || dryRun || settings.endAction == .sleep
                ? nil : Self.consentIssue(automationPermission),
            privilegeInstallProblem: privilegeInstallProblem,
            olderRuleGrantsShutdown: olderRuleGrantsShutdown && !dryRun,
            idleSleepPrevented: policy.idleAwake == .holding,
            keepAwakeWhileWorking: settings.keepAwakeWhileWorking,
            sleepDisabledStuck: StuckAwake.isStuck(
                privilege: privilege, ownsSleepDisabled: ownsSleepDisabled, sleepDisabled: power.sleepDisabled),
            controlSocketUnavailable: controlSocketUnavailable,
            waitingHoldSeconds: waitingHoldSeconds,
            waitingHoldGrace: WaitingHold.holdingGrace(policy.shutdown, agentCount: agentCount, secondsLeft: waitingHoldSeconds),
            endAction: settings.endAction,
            endActionLocked: { if case .countdown = policy.shutdown { true } else { false } }(),
            manualHold: ManualHoldDisplay(policy.manualHold, now: now),
            showsNotificationHint: !settings.notificationsEnabled && !settings.notificationHintDismissed,
            showsToolBadges: snapshot.showsToolBadges,
            showsProfiles: snapshot.showsProfiles,
            displayHeld: policy.displayAssertionHeld,
            uncertainCount: snapshot.uncertainCount,
            loginItemRefused: loginItemRefused,
            shutdownFallsBackToSleep: EndAction.shutdownFallsBackToSleep(automation: automationPermission, dryRun: dryRun))
    }

    static func consentIssue(_ permission: AppleEventPermission) -> AppleEventPermission? {
        permission == .granted ? nil : permission
    }

    /// The end action the texts are worded for: `sleep` whenever the Mac will sleep.
    public var wordedEndAction: EndAction { endAction.worded(willSleep: endActionWillSleep) }

    // MARK: Text, in the current language (computed when drawn)

    /// "sleeping in N s if the Mac is still on" while a fired shutdown's follow-up is pending.
    public var pendingShutdownDetail: String? {
        pendingSleepSecondsLeft.map {
            L10n.current.pendingSleepDetail(secondsLeft: $0, resetFailed: pendingSleepResetFailed)
        }
    }

    /// Under the shutdown switch while it is on and the Automation consent is missing or refused.
    public var automationConsentLine: String? {
        switch automationConsentIssue {
        case .wouldPrompt: AutomationConsent.requestedWarning
        case .denied: AutomationConsent.deniedWarning
        case .unknown: AutomationConsent.notGrantedWarning
        case .granted, nil: nil
        }
    }

    /// Under the lid-closed switch after a failed install of the permission.
    public var privilegeInstallLine: String? { privilegeInstallProblem?.line }

    /// The full sentence with the rule, as the help of the line above; nil when the line already
    /// says all of it.
    public var privilegeInstallDetail: String? {
        guard let problem = privilegeInstallProblem, problem.detail != problem.line else { return nil }
        return problem.detail
    }

    /// Under the lid-closed switch while the rule of an earlier version is still in place.
    public var olderRuleLine: String? { olderRuleGrantsShutdown ? L10n.current.olderRuleLine : nil }

    /// On the panel while some live session cannot be judged; nil when none.
    public var uncertainLine: String? {
        uncertainCount > 0 ? L10n.current.uncertainDisplayLine(uncertainCount, action: wordedEndAction) : nil
    }

    /// In the footer while the display assertion is held.
    public var displayHeldLine: String? { displayHeld ? L10n.current.displayHeldLine : nil }

    /// In the footer while the idle-sleep assertion is held (correction D).
    public var idleSleepLine: String? { idleSleepPrevented ? IdleAwakeState.preventedLine : nil }

    /// After "Open at Login" was refused for this copy; nil otherwise.
    public var loginItemLine: String? { loginItemRefused ? L10n.current.loginItemRefusedLine : nil }

    /// Above the footer when the control socket could not be opened; nil when it answers.
    public var controlSocketProblem: String? { controlSocketUnavailable ? Self.controlSocketUnavailableLine : nil }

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
            status: session.status, pid: session.pid, cwd: session.cwd, kind: session.kind, source: session.source,
            profile: session.profile)
    }

    /// Status line at the top: "3 agents at work", "1 agent at work", "Nobody at work", or
    /// "Nobody at work · 1 session waiting (7 min left)" while waiting sessions alone hold the work
    /// present.
    public var headline: String {
        switch agentCount {
        case 0:
            if let left = waitingHoldSeconds, !waiting.isEmpty {
                WaitingHold.headline(waitingSessions: waiting.count, secondsLeft: left)
            } else {
                L10n.current.nobodyAtWork
            }
        default: L10n.current.agentsAtWork(agentCount)
        }
    }

    /// Set while armed and held only by waiting sessions (`WaitingHold.shutdownDetail`).
    public var waitingHoldShutdownDetail: String? {
        guard let grace = waitingHoldGrace, let left = waitingHoldSeconds else { return nil }
        return WaitingHold.shutdownDetail(grace: grace, secondsLeft: left, action: wordedEndAction)
    }

    /// Line under the end-action switch: the waiting-hold variant when set, else the state's
    /// detail, worded for `endAction`.
    public var shutdownDetail: String { waitingHoldShutdownDetail ?? shutdown.detail(for: wordedEndAction) }

    /// The end-action switch's title: "Shut down when everyone is done" or "Sleep when everyone is done".
    public var shutdownSwitchTitle: String { L10n.current.endActionSwitchTitle(endAction) }

    /// Which countdown the panel shows while `countdownSecondsLeft` is set.
    public var countdownKind: CountdownKind { .endAction(wordedEndAction) }

    public var isEmpty: Bool { sessions.isEmpty && waiting.isEmpty }

    /// Line under the lid switch: the state's detail, plus "always" while a scope of `always` is
    /// what holds the Mac awake; `StuckAwake.line` whatever the switch says when stuck.
    public var lidAwakeDetail: String {
        if sleepDisabledStuck { return StuckAwake.line }
        return lidAwake == .holding && lidAwakeScope == .always
            ? "\(lidAwake.detail) · \(L10n.current.lidAwakeAlwaysSuffix)" : lidAwake.detail
    }

    /// Seconds left when the countdown panel must be on screen, nil otherwise.
    public var countdownSecondsLeft: Int? {
        if case .countdown(let left) = shutdown { return left }
        return nil
    }
}
