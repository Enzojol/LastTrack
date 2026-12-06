import LastTrackCore

/// What the front panel shows for a `PopoverState`, decided in one place so every state has a
/// home and the tests can check it without drawing: legends, lamps, the line under each switch
/// and what kind of line it is, the warnings. The text all comes from `L10n.current`.
struct PanelModel: Equatable {
    struct LegendItem: Equatable {
        var text: String
        var lit: Bool
        var amber: Bool
    }

    enum Lamp: Equatable {
        case off
        /// Switch on, holding nothing right now (ready, paused by a guard, a fired shutdown's
        /// follow-up).
        case dim
        case lit

        var level: Double {
            switch self {
            case .off: 0
            case .dim: 0.45
            case .lit: 1
            }
        }
    }

    /// The line under a switch.
    enum Detail: Equatable {
        /// Grey print: the state.
        case plain(String)
        /// Amber print: a countdown runs.
        case alert(String)
        /// The lid rule is missing: the line is a button that opens the administrator prompt.
        case permissionLink(String)
        /// SleepDisabled stuck at 1: the warning, then "Restore sleep" and "reinstall permission".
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
        var lamp: Lamp
        var amberLamp: Bool
        var detail: Detail
    }

    var headline: String
    /// The part of the headline after " · " (the waiting hold), on its own smaller line.
    var subline: String?
    var legends: [LegendItem]
    var showsTracks: Bool
    /// Under the dashes of the idle display (nil while tracks show): the bright line only when
    /// nothing holds the Mac awake or shuts it down, then the invitation to start a session.
    var standby: Standby?
    var shutdown: SwitchModel
    var lid: SwitchModel
    /// Under the shutdown switch: the Automation consent is missing or refused.
    var consentLine: String?
    /// At the bottom of the strip: the control socket could not be opened.
    var problemLine: String?
    var idleSleepLine: String?
    var powerLine: String
    /// Dry run: VoiceOver hears it with the switches header, the display lights a legend.
    var dryRun: Bool

    init(_ state: PopoverState) {
        let strings = L10n.current
        let parts = state.headline.components(separatedBy: " · ")
        headline = parts[0]
        subline = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil

        let shutdownLit = state.shutdown.switchIsOn || state.pendingSleepSecondsLeft != nil
        legends = [
            LegendItem(text: strings.agentsSection, lit: state.agentCount > 0, amber: false),
            LegendItem(text: strings.rowLidClosed, lit: state.lidAwake == .holding, amber: false),
            LegendItem(text: strings.rowShutdown, lit: shutdownLit, amber: true),
        ]
        if state.dryRun {
            legends.append(LegendItem(text: strings.dryRunBadge, lit: true, amber: true))
        }
        showsTracks = !state.isEmpty
        if showsTracks {
            standby = nil
        } else {
            // "The Mac can sleep" would be false while the lid rule holds, sleep is stuck off,
            // another process blocks idle sleep, or a shutdown or its follow-up is on its way.
            let heldOrEnding = state.lidAwake == .holding || state.sleepDisabledStuck || state.idleSleepPrevented
                || state.countdownSecondsLeft != nil || state.pendingSleepSecondsLeft != nil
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
        let shutdownLamp: Lamp = switch state.shutdown {
        case .disarmed: state.pendingSleepSecondsLeft != nil ? .dim : .off
        case .waitingForAgent, .armed, .countdown: .lit
        }
        shutdown = SwitchModel(
            title: strings.shutdownSwitchTitle, isOn: state.shutdown.switchIsOn, lamp: shutdownLamp, amberLamp: true,
            detail: shutdownDetail)

        let lidLamp: Lamp = switch state.lidAwake {
        case .off, .needsPermission: .off
        case .holding: .lit
        case .ready, .releasedBattery, .releasedThermal, .releasedTimeLimit: .dim
        }
        let lidDetail: Detail = if state.sleepDisabledStuck {
            .stuck(state.lidAwakeDetail)
        } else if state.lidAwake == .needsPermission {
            .permissionLink(state.lidAwakeDetail)
        } else {
            .plain(state.lidAwakeDetail)
        }
        lid = SwitchModel(
            title: strings.lidAwakeSwitchTitle, isOn: state.lidAwake.switchIsOn, lamp: lidLamp, amberLamp: false,
            detail: lidDetail)

        consentLine = state.automationConsentLine
        problemLine = state.controlSocketProblem
        idleSleepLine = state.idleSleepLine
        powerLine = state.power.summary
    }
}
