import Foundation
import LastTrackCore

/// What the menu-bar panel shows for a `PopoverState`, decided in one place so every state has a
/// home and the tests can check it without drawing: the badges, the state mark and the line under
/// each switch and what kind of line it is, the warnings. The text all comes from `L10n.current`.
struct PanelModel: Equatable {
    /// One of the small status badges under the headline.
    struct Badge: Equatable {
        /// Which state the badge stands for, so the panel can give it its symbol.
        enum Kind: Equatable {
            case agents
            case lidHold
            case shutdown
            case sleep
            case manualHold
            case dryRun
        }

        var kind: Kind
        /// The word the badge draws, in sentence case.
        var text: String
        /// The state is on; only active badges show.
        var active: Bool
        /// Drawn in the caution colour (the end action, a dry run).
        var caution: Bool
        /// Shown after the word, as it is (the manual hold's time left).
        var detail: String? = nil
    }

    /// The end-action choice (shut down or sleep) under the first switch.
    struct Selector: Equatable {
        var action: EndAction
        /// A countdown runs: the choice cannot change.
        var locked: Bool
    }

    /// The small state mark before a switch's line.
    enum Indicator: Equatable {
        case off
        /// Switch on, holding nothing right now (ready, paused by a guard, a fired shutdown's
        /// follow-up).
        case standby
        /// Switch on and doing its job.
        case active
    }

    /// The line under a switch.
    enum Detail: Equatable {
        /// Secondary text: the state.
        case plain(String)
        /// Caution text: a countdown runs.
        case alert(String)
        /// The lid rule is missing: the line is a button that opens the administrator prompt.
        case permissionLink(String)
        /// SleepDisabled stuck at 1: the warning, then "Restore sleep" and "Reinstall permission".
        case stuck(String)
        /// A fired shutdown's follow-up will put the Mac to sleep: the line, then "Cancel".
        case pending(String)

        var text: String {
            switch self {
            case .plain(let text), .alert(let text), .permissionLink(let text), .stuck(let text), .pending(let text): text
            }
        }
    }

    struct Standby: Equatable {
        var canSleep: String?
        var invite: String
    }

    struct SwitchModel: Equatable {
        var title: String
        var isOn: Bool
        var indicator: Indicator
        /// The active mark takes the caution colour (the end action) rather than the working one.
        var caution: Bool
        var detail: Detail
    }

    var headline: String
    /// The part of the headline after " · " (the waiting hold), on its own smaller line.
    var subline: String?
    var badges: [Badge]
    /// The badges the panel draws: the active ones, without the agents badge, which the headline
    /// already says.
    var shownBadges: [Badge] { badges.filter { $0.active && $0.kind != .agents } }
    /// Sessions are listed (at work, waiting, or of unknown state).
    var showsAgents: Bool
    /// The empty state while nobody is listed (nil otherwise): "the Mac can sleep" only when
    /// nothing holds the Mac awake or shuts it down, then the invitation to start a session.
    var standby: Standby?
    var shutdown: SwitchModel
    var lid: SwitchModel
    /// Under the shutdown switch: the Automation consent is missing or refused.
    var consentLine: String?
    /// Under the lid-closed switch: installing the permission failed, and why.
    var privilegeLine: String?
    /// The help of that line: the full sentence with the rule, when the line is shorter than it.
    var privilegeDetail: String?
    /// Under the lid-closed switch: the rule of an earlier version still grants a shutdown, with
    /// the button that reinstalls the permission.
    var olderRuleLine: String?
    /// After the switches: the control socket could not be opened.
    var problemLine: String?
    /// After the switches: "Open at Login" was refused for this copy.
    var loginItemLine: String?
    var idleSleepLine: String?
    var powerLine: String
    /// Dry run: VoiceOver hears it with the switches header, and a badge shows it.
    var dryRun: Bool
    var selector: Selector
    /// The manual hold's badge, for VoiceOver: "keep awake, 1 h 59 left"; nil without a hold.
    var manualHoldAccessibility: String?
    /// The one quiet line offering to turn notifications on.
    var notificationHint: Bool
    /// Under the agents: live sessions whose state cannot be told.
    var uncertainLine: String?
    /// In the footer while the display is kept on.
    var displayHeldLine: String?

    init(_ state: PopoverState) {
        let strings = L10n.current
        let parts = state.headline.components(separatedBy: " · ")
        headline = parts[0]
        subline = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil

        let shutdownLit = state.shutdown.switchIsOn || state.pendingSleepSecondsLeft != nil
        // The third badge names what the end action will do: the shutdown's own word, or
        // "sleep" while the Mac will sleep.
        let endBadge = !state.endActionWillSleep
            ? Badge(kind: .shutdown, text: strings.rowShutdown, active: shutdownLit, caution: true)
            : Badge(kind: .sleep, text: strings.rowEndActionSleep, active: shutdownLit, caution: true)
        badges = [
            Badge(kind: .agents, text: strings.agentsSection, active: state.agentCount > 0, caution: false),
            Badge(kind: .lidHold, text: strings.rowLidClosed, active: state.lidAwake == .holding, caution: false),
            endBadge,
        ]
        if let hold = state.manualHold {
            badges.append(Badge(
                kind: .manualHold, text: strings.manualHoldBadge, active: true, caution: false, detail: hold.remaining))
            manualHoldAccessibility = strings.manualHoldAccessibility(remaining: hold.remaining)
        } else {
            manualHoldAccessibility = nil
        }
        if state.dryRun {
            badges.append(Badge(kind: .dryRun, text: strings.rowDryRun, active: true, caution: true))
        }
        showsAgents = !state.isEmpty
        if showsAgents {
            standby = nil
        } else {
            // "The Mac can sleep" would be false while the lid rule holds, sleep is stuck off,
            // another process blocks idle sleep, or a shutdown or its follow-up is on its way.
            let heldOrEnding = state.lidAwake == .holding || state.sleepDisabledStuck || state.idleSleepPrevented
                || state.countdownSecondsLeft != nil || state.pendingSleepSecondsLeft != nil
                || state.manualHold != nil || state.displayHeld
            standby = Standby(canSleep: heldOrEnding ? nil : strings.standbyCanSleep, invite: strings.standbyInvite)
        }
        dryRun = state.dryRun

        let shutdownDetail: Detail
        if let pending = state.pendingShutdownDetail {
            shutdownDetail = .pending(pending)
        } else if case .countdown = state.shutdown {
            shutdownDetail = .alert(state.shutdownDetail)
        } else {
            shutdownDetail = .plain(state.shutdownDetail)
        }
        let shutdownIndicator: Indicator = switch state.shutdown {
        case .disarmed: state.pendingSleepSecondsLeft != nil ? .standby : .off
        case .waitingForAgent, .armed, .countdown: .active
        }
        shutdown = SwitchModel(
            title: state.shutdownSwitchTitle, isOn: state.shutdown.switchIsOn, indicator: shutdownIndicator,
            caution: true, detail: shutdownDetail)

        let lidIndicator: Indicator = switch state.lidAwake {
        case .off, .needsPermission: .off
        case .holding: .active
        case .ready, .releasedBattery, .releasedThermal, .releasedTimeLimit: .standby
        }
        let lidDetail: Detail = if state.sleepDisabledStuck {
            .stuck(state.lidAwakeDetail)
        } else if state.lidAwake == .needsPermission {
            .permissionLink(state.lidAwakeDetail)
        } else {
            .plain(state.lidAwakeDetail)
        }
        lid = SwitchModel(
            title: strings.lidAwakeSwitchTitle, isOn: state.lidAwake.switchIsOn, indicator: lidIndicator,
            caution: false, detail: lidDetail)

        consentLine = state.automationConsentLine.map(Self.keepingProductName)
        privilegeLine = state.privilegeInstallLine.map(Self.keepingProductName)
        privilegeDetail = state.privilegeInstallDetail.map(Self.keepingProductName)
        olderRuleLine = state.olderRuleLine.map(Self.keepingProductName)
        problemLine = state.controlSocketProblem.map(Self.keepingProductName)
        loginItemLine = state.loginItemLine.map(Self.keepingProductName)
        // With nobody listed, the manual hold is what prevents idle sleep: the line says so
        // rather than blaming agents.
        idleSleepLine = state.idleSleepLine.map { line in
            Self.keepingProductName(state.manualHold != nil && state.isEmpty ? strings.manualHoldPreventsSleepLine : line)
        }
        powerLine = state.power.summary
        selector = Selector(action: state.endAction, locked: state.endActionLocked)
        notificationHint = state.showsNotificationHint
        uncertainLine = state.uncertainLine.map(Self.keepingProductName)
        displayHeldLine = state.displayHeldLine.map(Self.keepingProductName)
    }

    /// The text with the product name's space made a no-break space, so a line never breaks inside
    /// the name. The words themselves stay as the language tables write them.
    static func keepingProductName(_ text: String) -> String {
        text.replacingOccurrences(
            of: LastTrackVersion.appName,
            with: LastTrackVersion.appName.replacingOccurrences(of: " ", with: noBreakSpace))
    }

    /// The no-break space the language tables use, so the product name and the tables agree.
    private static let noBreakSpace = FrenchTypography.noBreakSpace
}
