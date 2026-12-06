import Foundation

/// Every user-facing string, in one language. `English` is the reference; each requirement's
/// comment gives its English text so a translator sees the tone without opening another file.
///
/// Constant strings are stored properties in the language types, so `LocalizationTests` finds
/// every one of them by reflection and fails on a blank. Strings with values are methods; the
/// language owns its plural rules and its typography.
///
/// Not here on purpose: log lines (English, for whoever reads the log), the idle-sleep assertion
/// name shown by `pmset -g assertions` (system-visible, so one English name), JSON keys and state
/// codes (machine output), and the elapsed-time format ("45 s", "12 min", "1 h 04", `ElapsedFormatter`),
/// which is the same in every language.
///
/// See `Language` for how the language is chosen and how to add one.
public protocol Localization: Sendable {
    // MARK: Shared

    /// "lasttrack: ", "Warning: ": a word followed by a colon, as this language punctuates it.
    func colon(_ head: String) -> String
    /// A setting that is on or off: "on", "off".
    var settingOn: String { get }
    var settingOff: String { get }
    var yes: String { get }
    var no: String { get }

    // MARK: Popover

    /// "Shut down when everyone is done"
    var shutdownSwitchTitle: String { get }
    /// "Stay awake with the lid closed"
    var lidAwakeSwitchTitle: String { get }
    /// Footer menu toggle: "Prevent Sleep While Agents Work"
    var keepAwakeMenuItem: String { get }
    /// Footer menu toggle: "Open at Login"
    var launchAtLoginMenuItem: String { get }
    /// Footer menu: "Quit"
    var quitMenuItem: String { get }
    /// "Cancel"
    var cancel: String { get }
    /// Stamped section labels, upper case: "AT WORK", "WAITING", "SWITCHES".
    var agentsSection: String { get }
    var waitingSection: String { get }
    var switchesSection: String { get }
    /// Stamp shown by a dry-run instance: "DRY RUN"
    var dryRunBadge: String { get }
    /// VoiceOver label of a section label: "switches", "switches, dry run".
    func sectionAccessibility(_ title: String, dryRun: Bool) -> String
    /// VoiceOver label of the footer menu: "Last Track menu"
    var menuAccessibility: String { get }

    /// Headline with nobody at work: "Nobody at work"
    var nobodyAtWork: String { get }
    /// On the idle display, under the dashes, when nothing holds the Mac awake: "The Mac can sleep."
    var standbyCanSleep: String { get }
    /// On the idle display, under the dashes: "Start a Claude Code session and it plays here."
    var standbyInvite: String { get }
    /// "1 agent at work", "3 agents at work"
    func agentsAtWork(_ count: Int) -> String
    /// While waiting sessions alone hold the work present:
    /// "Nobody at work · 1 session waiting (7 min left)". `remaining` is "7 min" or "45 s".
    func waitingHoldHeadline(sessions: Int, remaining: String) -> String
    /// Under a session that waits for the owner: "waiting for you"
    var waitingForYou: String { get }
    /// Row standing for the subagents not shown: "+ 4 more"
    func moreChildren(_ count: Int) -> String
    /// VoiceOver label of that row: "and 4 more agents"
    func moreChildrenAccessibility(_ count: Int) -> String
    /// A session whose process is stopped: "suspended"
    var suspended: String { get }
    /// "1 background command", "2 background commands"
    func backgroundCommands(_ count: Int) -> String
    /// "1 idle command (ignored for sleep)", "2 idle commands (ignored for sleep)"
    func idleCommands(_ count: Int) -> String
    /// End of a session's VoiceOver label: "working for 12 min"
    func workingFor(_ elapsed: String) -> String
    /// A session working through background commands only: "idle for 12 min"
    func idleFor(_ elapsed: String) -> String
    /// VoiceOver label of a subagent row: "build:ui, running for 12 min"
    func childAccessibility(name: String, elapsed: String) -> String
    /// VoiceOver label of a waiting row: "Gym tracker, waiting for you, 3 min"
    func waitingAccessibility(name: String, elapsed: String) -> String
    /// Footer: "Power adapter · 82% · temperature normal", "Battery · charge unreadable · temperature high"
    func powerSummary(onBattery: Bool, percent: Int?, unreadable: Bool, thermal: ThermalLevel) -> String
    /// VoiceOver label of that line: "Power: ..."
    func powerAccessibility(_ summary: String) -> String
    /// VoiceOver label of the menu-bar item: "Last Track, 3 agents, shutdown armed"
    func barAccessibility(symbol: BarSymbol, count: Int?) -> String
    /// Tooltip of "permission needed" and "reinstall permission":
    /// "Opens the administrator prompt that grants the permission"
    var permissionPromptHelp: String { get }
    /// Tooltip of "Restore sleep": "Opens the administrator prompt that resets SleepDisabled to 0"
    var resetSleepHelp: String { get }
    /// VoiceOver label of the "permission needed" button: "Permission needed"
    var permissionNeededAccessibility: String { get }
    /// VoiceOver label of the cancel link of a pending sleep: "Cancel sleep"
    var cancelSleepAccessibility: String { get }
    /// Above the footer when the control socket could not be opened.
    var controlSocketUnavailable: String { get }

    // MARK: Lid-closed switch

    /// Line under the lid switch: "off", "permission needed", "ready, no agents", "on",
    /// "paused: battery at 12%", "paused: battery unreadable", "paused: Mac too hot".
    func lidAwakeDetail(_ state: LidAwakeState) -> String
    /// Appended as "on · always" while a scope of `always` holds the Mac awake: "always"
    var lidAwakeAlwaysSuffix: String { get }
    /// The scope in the CLI: "while agents work", "always".
    func lidScope(_ scope: LidAwakeScope) -> String
    /// `StuckAwake`: "The Mac can’t sleep (SleepDisabled=1)"
    var stuckLine: String { get }
    /// Its main button: "Restore sleep"
    var stuckResetAction: String { get }
    /// Its second choice: "reinstall permission"
    var stuckReinstallAction: String { get }
    /// The same, in doctor, with what to do.
    var stuckDoctorNote: String { get }
    /// `lidAwake.problem` in the status: SleepDisabled is not what the switch asks.
    func sleepDisabledProblem(_ problem: SleepDisabledProblem) -> String

    // MARK: Idle sleep

    /// Status, doctor and footer: "idle sleep prevented: agents at work", "idle sleep allowed: no agents"...
    func idleSleepDetail(_ state: IdleAwakeState) -> String
    /// The setting's name in the CLI: "Prevent sleep while agents work"
    var idleSleepSettingName: String { get }

    // MARK: Shutdown switch

    /// Line under the shutdown switch: "off", "armed, waiting for an agent",
    /// "armed, shuts down 2 min after the last agent", "shutting down in 43 s".
    func shutdownDetail(_ display: ShutdownDisplay) -> String
    /// Armed and held only by waiting sessions:
    /// "armed, holding 7 min more for waiting sessions, then shuts down after 2 min".
    func waitingHoldShutdownDetail(remaining: String, grace: String) -> String
    /// After a fired shutdown: "sleeping in 42 s if the Mac is still on", plus
    /// " (SleepDisabled could not be reset to 0)" when that failed.
    func pendingSleepDetail(secondsLeft: Int, resetFailed: Bool) -> String
    /// Under the switch and in the arm reply while the Automation consent dialog is open.
    var consentRequested: String { get }
    /// Under the switch and in the arm reply when the consent was refused.
    var consentDenied: String { get }
    /// Doctor, before any arm has asked.
    var consentNotYetAskedNote: String { get }
    /// Doctor, after a refusal.
    var consentDeniedNote: String { get }

    // MARK: Countdown panel

    /// "SHUTTING DOWN", "GOING TO SLEEP" (upper case, stamped).
    func countdownTitle(pending: Bool) -> String
    /// VoiceOver: "Shutting down in 1 second", "Sleeping in 43 seconds".
    func countdownSpoken(secondsLeft: Int, pending: Bool) -> String
    /// "Every agent is done.", with the dry-run and pending variants.
    func countdownSubtitle(pending: Bool, dryRun: Bool) -> String
    /// VoiceOver label of the big button: "Cancel shutdown", "Cancel sleep".
    func countdownCancelAccessibility(pending: Bool) -> String

    // MARK: CLI help

    /// First line, after "lasttrack: ".
    var helpSummary: String { get }
    var helpUsageTitle: String { get }
    /// Usage after the command name, and the description lines (laid out by `CLIRender`).
    var helpCommands: [HelpEntry] { get }
    var helpOptionsTitle: String { get }
    var helpOptions: [HelpEntry] { get }
    /// The sections after the options, each line indented by two spaces.
    var helpSections: [HelpSection] { get }
    /// Starts the short usage after a usage error: "usage:"
    var shortUsageLead: String { get }

    // MARK: CLI status

    /// "Last Track · app running", "Last Track · app not running (local scan, switches unavailable)"
    func statusTitle(running: Bool) -> String
    /// Row labels of `lasttrack status`.
    var rowWork: String { get }
    var rowWarning: String { get }
    var rowShutdown: String { get }
    var rowLidClosed: String { get }
    var rowIdleSleep: String { get }
    var rowPower: String { get }
    /// After a pending sleep: "to stop it: lasttrack shutdown cancel"
    var pendingFallbackHint: String { get }
    /// `lasttrack agents` with nobody listed: "Nobody at work."
    var nobodyAtWorkSentence: String { get }
    /// "1 session", "2 sessions"
    func sessionCount(_ count: Int) -> String
    /// "sessions unreadable"
    var scanFailed: String { get }
    /// "1 session in an unknown state (unrecognized session format?)"
    func uncertainSessions(_ count: Int) -> String
    /// "<reasons>: the shutdown waits"
    func shutdownHeldOff(_ reasons: String) -> String
    /// A switch confirmation without a state: "Stay awake with the lid closed: unknown state."
    func unknownState(_ title: String) -> String
    /// After arming: "The Mac will shut down after the last agent. To cancel: lasttrack shutdown disarm"
    var shutdownArmedReminder: String { get }
    /// "already armed (grace 2 min), --grace 10 ignored"
    func graceIgnored(kept: String, requested: Int) -> String
    /// Appended to a confirmation from a dry-run instance: " (dry run)"
    var dryRunSuffix: String { get }

    // MARK: CLI doctor

    var doctorTitle: String { get }
    var doctorOfflineTitle: String { get }
    var rowSudoersRule: String { get }
    var rowAppleEvent: String { get }
    var rowLoginItem: String { get }
    var rowSleepBlockedByUs: String { get }
    var rowBootReset: String { get }
    var rowDryRun: String { get }
    var rowAppVersion: String { get }
    var rowCLIVersion: String { get }
    var rowApp: String { get }
    /// Claude Code version when no session is live: "no session"
    var noSession: String { get }
    var versionsDiffer: String { get }
    /// The app in the offline doctor: "not running"
    var appNotRunning: String { get }
    /// Last line of the offline doctor.
    var startAppForMore: String { get }
    func privilegeStatus(_ status: PrivilegeStatus) -> String
    func bootReset(installed: Bool) -> String
    func appleEventStatus(_ permission: AppleEventPermission) -> String
    func loginItemStatus(_ status: LoginItemStatus) -> String

    // MARK: CLI errors (after "lasttrack: ")

    func usageProblem(_ problem: UsageProblem) -> String
    var dryRunFlagMismatch: String { get }
    var unexpectedReplyScanningLocally: String { get }
    var badReplyScanningLocally: String { get }
    /// `lasttrack wait` returning: "Nobody at work any more."
    var waitDone: String { get }
    var waitTimedOut: String { get }
    var answeredByDryRun: String { get }
    /// "Warning: <text>"
    func warning(_ text: String) -> String
    var timedOutCurrentState: String { get }
    var timedOutUnknownState: String { get }
    var noDryRunInstance: String { get }
    var appNotInstalled: String { get }
    var appLaunchedNoAnswer: String { get }
    var appTimedOut: String { get }
    var appUnreadableReply: String { get }
    var appUnreachable: String { get }
    var appUnexpectedReply: String { get }
    var jsonWriteFailed: String { get }

    // MARK: Control replies

    var requestTooLong: String { get }
    var requestIncomplete: String { get }
    var requestInvalid: String { get }
    var replyUnreadable: String { get }
    var unknownRequest: String { get }
    var appQuitting: String { get }
    var permissionMissingReply: String { get }
    var dryRunRequiredReply: String { get }

    // MARK: Doctor notes

    var dryRunNote: String { get }
    var dryRunSudoersNote: String { get }
    var scanFailedNote: String { get }
    func uncertainNote(_ count: Int) -> String
    var idlePreventedNote: String { get }
    var idleOffNote: String { get }
    func bootResetMissingNote(path: String) -> String
    var sudoersMissingNote: String { get }
    var notInstalledCopyNote: String { get }

    // MARK: Uninstall cleanup

    var stillRunning: String { get }
    func ruleKept(_ path: String) -> String
    func bootResetKept(_ path: String) -> String
    func adminWindowWillOpen(removing first: String, and second: String) -> String
    var removalCancelled: String { get }
    var resetByHand: String { get }

    // MARK: System

    /// The administrator dialog that installs the sudoers rule.
    var installPrompt: String { get }
    /// The administrator dialog that removes it.
    var removePrompt: String { get }
}

/// One command or option in the CLI help: what follows the command name, then its description.
public struct HelpEntry: Equatable, Sendable {
    public var usage: String
    public var lines: [String]

    public init(_ usage: String, _ lines: [String] = []) {
        self.usage = usage
        self.lines = lines
    }
}

/// A titled block of the CLI help.
public struct HelpSection: Equatable, Sendable {
    public var title: String
    public var lines: [String]

    public init(_ title: String, _ lines: [String]) {
        self.title = title
        self.lines = lines
    }
}

/// A usage mistake on the command line, worded by the language (`Localization.usageProblem`).
public enum UsageProblem: Equatable, Sendable {
    case noCommand
    case alwaysWithIdle
    /// `got` nil: nothing after "awake idle".
    case idleExpectsOnOff(got: String?)
    case extraArguments(command: String, extra: String)
    case alwaysOnlyWithOn
    case awakeExpectsOnOff(got: String)
    case graceOnlyWithArm
    case shutdownExpectsAction(got: String)
    case unknownCommand(String)
    case graceRange(min: Int, max: Int)
    case timeoutNotPositive
    case missingValue(option: String)
    case unknownOption(command: String, option: String)
    case missingArgument(command: String)
}
