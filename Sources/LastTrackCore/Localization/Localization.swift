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
    /// Section names, written in capitals: "AT WORK", "WAITING", "SWITCHES". VoiceOver hears them as the
    /// panel's headers and the command line prints them as titles.
    var agentsSection: String { get }
    var waitingSection: String { get }
    var switchesSection: String { get }
    /// Name of a dry-run instance, written in capitals: "DRY RUN"
    var dryRunBadge: String { get }
    /// VoiceOver label of a section name: "switches", "switches, dry run".
    func sectionAccessibility(_ title: String, dryRun: Bool) -> String
    /// VoiceOver label of the footer menu: "Last Track menu"
    var menuAccessibility: String { get }

    /// Headline with nobody at work: "Nobody at work"
    var nobodyAtWork: String { get }
    /// On the empty panel, when nothing holds the Mac awake: "The Mac can sleep."
    var standbyCanSleep: String { get }
    /// On the empty panel: "Start a coding agent and it shows up here."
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
    /// Tooltip of "permission needed" and "Reinstall permission":
    /// "Opens the administrator prompt that grants the permission"
    var permissionPromptHelp: String { get }
    /// Under the lid-closed switch when installing the permission failed: "The permission could
    /// not be installed: ..." and the one cause, short enough for two lines of the panel.
    func privilegeInstallProblem(_ problem: PrivilegeInstallProblem) -> String
    /// The same sentence with the complete rule (characters, length, refused words), for doctor
    /// and for whoever looks for detail.
    func privilegeInstallDetail(_ problem: PrivilegeInstallProblem) -> String
    /// Under the lid-closed switch while the rule of an earlier version, which also granted a
    /// shutdown without a password, is still in place.
    var olderRuleLine: String { get }
    /// Tooltip of "Restore sleep": "Opens the administrator prompt that resets SleepDisabled to 0"
    var resetSleepHelp: String { get }
    /// VoiceOver label of the "permission needed" button: "Permission needed"
    var permissionNeededAccessibility: String { get }
    /// VoiceOver label of the cancel link of a pending sleep: "Cancel sleep"
    var cancelSleepAccessibility: String { get }
    /// Above the footer when the control socket could not be opened.
    var controlSocketUnavailable: String { get }
    /// On the panel after "Open at Login" was refused for this copy.
    var loginItemRefusedLine: String { get }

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
    /// Its second choice: "Reinstall permission"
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
    /// Under the switch and in the arm reply while the Automation consent dialog is open; says the
    /// Mac sleeps instead of shutting down without it.
    var consentRequested: String { get }
    /// Under the switch and in the arm reply when the consent was refused: the Mac sleeps instead.
    var consentDenied: String { get }
    /// Under the switch, in the status and in the arm reply when the consent could not be read: it
    /// counts as not granted, and the Mac sleeps instead.
    var consentNotGranted: String { get }
    /// Doctor, before any arm has asked.
    var consentNotYetAskedNote: String { get }
    /// Doctor, after a refusal.
    var consentDeniedNote: String { get }

    // MARK: Countdown panel

    /// The alert's title: "Shutting down", "Going to sleep".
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
    /// The status row of the end-action switch when its action is sleep.
    var rowEndActionSleep: String { get }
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
    /// The same, when the end action is sleep: "<reasons>: sleep waits".
    func sleepHeldOff(_ reasons: String) -> String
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
    /// Doctor: the rule of an earlier version still grants `/sbin/shutdown -h now`.
    var olderRuleNote: String { get }
    /// A `CLAUDE_CONFIG_DIR` found in a process's environment that points outside the home folder
    /// or into a folder macOS guards (Documents, Desktop, Downloads, iCloud Drive, a volume).
    func skippedClaudeRootNote(path: String) -> String
    /// A `CODEX_HOME` found in a Codex process's environment and left unread for the same reasons.
    func skippedCodexRootNote(path: String) -> String
    var sudoersMissingNote: String { get }
    /// This copy cannot be an Open at Login item (translocated, on a volume, in a build folder).
    var notInstalledCopyNote: String { get }
    /// The login item file points at a program that no longer exists.
    func loginItemMissingNote(path: String) -> String
    /// The login item file points at another copy than the one running.
    func loginItemOtherCopyNote(path: String) -> String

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

    // MARK: End action

    /// The switch's title: "Shut down when everyone is done", "Sleep when everyone is done".
    func endActionSwitchTitle(_ action: EndAction) -> String
    /// The end action as a short title, for the selector and the badge: "Shut Down", "Sleep".
    func endActionSelectorLabel(_ action: EndAction) -> String
    /// The action inside a sentence, in the CLI and the Settings window: "shut down", "sleep".
    func endActionName(_ action: EndAction) -> String
    /// VoiceOver label of the selector: "End action"
    var endActionSelectorAccessibility: String { get }
    /// Line under the switch for the action (`shutdownDetail` for `.shutdown`): "off",
    /// "armed, waiting for an agent", "armed, sleeps 2 min after the last agent", "going to sleep in 43 s".
    func endActionDetail(_ display: ShutdownDisplay, action: EndAction) -> String
    /// `waitingHoldShutdownDetail` for the action:
    /// "armed, holding 7 min more for waiting sessions, then sleeps after 2 min".
    func waitingHoldEndActionDetail(remaining: String, grace: String, action: EndAction) -> String
    /// After arming from the CLI: "The Mac will sleep after the last agent. To cancel: lasttrack shutdown disarm"
    func endActionArmedReminder(_ action: EndAction) -> String
    /// The countdown panel's subtitle for the end action `sleep` (its title, spoken text and cancel
    /// label are the `pending: true` variants): "Every agent is done.", with a dry-run variant.
    func sleepCountdownSubtitle(dryRun: Bool) -> String
    /// Reply when the action is changed while a countdown runs.
    var endActionLocked: String { get }
    /// `config set notifications on` while macOS has not been asked: only the Settings window asks.
    var notificationsNeedSettingsReply: String { get }

    // MARK: Manual hold

    /// The word of the manual hold's badge while one runs: "Keep awake"
    var manualHoldBadge: String { get }
    /// VoiceOver label of that badge: "keep awake, 1 h 59 left", "keep awake until turned off".
    func manualHoldAccessibility(remaining: String?) -> String
    /// Status and CLI: "on, 1 h 59 left", "on until turned off". `remaining` is "1 h 59", "12 min".
    func manualHoldDetail(remaining: String?) -> String
    /// Status and CLI with no manual hold: "off"
    var manualHoldOff: String { get }
    /// Row label in `lasttrack status`: "Keep awake"
    var rowManualHold: String { get }
    /// The panel menu: submenu "Keep Awake", items "For 1 Hour", "Until a Time…", "Until Turned Off",
    /// "Stop Keeping Awake".
    var manualHoldMenu: String { get }
    func manualHoldForHours(_ hours: Int) -> String
    var manualHoldUntilTime: String { get }
    var manualHoldUntilOff: String { get }
    var manualHoldStop: String { get }
    /// The clock-time chooser: "Keep awake until", and its button "Start".
    var manualHoldClockPrompt: String { get }
    var manualHoldClockConfirm: String { get }

    // MARK: Agents and rows

    /// A row's tool mark in the command-line output when several are present, in capitals: "CLAUDE", "CODEX", "OTHER".
    func agentKindBadge(_ kind: AgentKind) -> String
    /// A row's tool mark in the panel when several are present, as the names are written: "Claude", "Codex", "Other".
    func agentKindMark(_ kind: AgentKind) -> String
    /// The tool in a sentence and for VoiceOver: "Claude Code", "Codex", "other agent".
    func agentKindName(_ kind: AgentKind) -> String
    /// Note on a row watched only by its process: "watched by its process"
    var processOnlyNote: String { get }
    /// VoiceOver, when rows carry their profile: "profile .claude-work"
    func profileAccessibility(_ profile: String) -> String
    /// VoiceOver action of a row that brings its application to the front: "Show its app"
    var showOwnerAppAction: String { get }
    /// `lidHoldCapHours` of 0: "no limit"
    var noLimit: String { get }
    /// After the lid row's scope in `lasttrack status`: "time limit 12 h", "no time limit".
    func lidCapNote(hours: Int) -> String
    /// Footer while the display assertion is held: "display kept on: agents at work"
    var displayHeldLine: String { get }

    // MARK: Notifications

    func notificationTitle(_ event: NotificationEvent) -> String
    /// `name` nil: the session is not named ("a session").
    func notificationBody(_ event: NotificationEvent, name: String?) -> String
    /// The panel's quiet line while notifications are off, its button and its dismiss button.
    var notificationHint: String { get }
    var notificationHintAction: String { get }
    var notificationHintDismiss: String { get }
    /// The permission, in the Settings window and doctor: "allowed", "refused by macOS: ...".
    func notificationAuthorizationStatus(_ authorization: NotificationAuthorization) -> String
    /// Under the master switch when the system refused.
    var notificationsRefusedLine: String { get }
    var rowNotifications: String { get }

    // MARK: Settings window and `lasttrack config`

    /// Panel menu: "Settings…"
    var settingsMenuItem: String { get }
    /// "Last Track Settings"
    var settingsWindowTitle: String { get }
    /// Section names of the Settings window, written in capitals: "WHEN EVERYONE IS DONE", "SLEEP AND
    /// POWER", ... The window shows them in sentence case.
    func configSectionTitle(_ section: ConfigSection) -> String
    /// The label of a setting: "Wait before the countdown".
    func configTitle(_ key: ConfigKey) -> String
    /// What the end-action row shows as its label, since the section header above it already says
    /// the setting's title: "Action". VoiceOver still hears the full title.
    var endActionRowLabel: String { get }
    /// One line under the label; nil when the label says it all.
    func configHelp(_ key: ConfigKey) -> String?
    /// A value for a person: "on", "2 min", "sleep", "15%", "no limit", "none", "System".
    func configValueText(_ key: ConfigKey, _ value: ConfigValue) -> String
    /// The language choices: nil "System", then each language in its own name.
    func languageChoiceName(_ language: Language?) -> String
    /// An empty list: "none"
    var listEmpty: String { get }
    /// List editing buttons: "Add", "Remove".
    var addEntry: String { get }
    var removeEntry: String { get }
    /// A refused setting name or value, for the window and the CLI.
    func configProblem(_ error: ConfigError) -> String
    /// `lasttrack config list` title: "Last Track · settings", with the not-running variant.
    func configListTitle(running: Bool) -> String
    /// A command the running app does not handle yet: "not implemented yet: hold."
    func notImplementedYet(_ what: String) -> String

    // MARK: Doctor additions

    var rowClaudeRoots: String { get }
    var rowPasswordAfterSleep: String { get }
    /// "asked at once", "asked after a delay", "unknown".
    func passwordAfterSleep(_ immediately: Bool?) -> String
    /// "Lock the screen when the lid closes" is on, but macOS waits before asking for the password.
    var lockWithoutPasswordNote: String { get }

    // MARK: Interface additions (the panel, the Settings window, the clock-time chooser)

    /// On the panel while live sessions cannot be judged: "1 session in an unknown state:
    /// keeps nothing awake, the shutdown waits", worded for the end action.
    func uncertainDisplayLine(_ count: Int, action: EndAction) -> String
    /// Placeholder of the field that adds an entry to a list setting: "command name", "folder path".
    func configEntryPlaceholder(_ key: ConfigKey) -> String
    /// In the footer while a manual hold, not an agent, prevents idle sleep.
    var manualHoldPreventsSleepLine: String { get }
    /// VoiceOver hint of a session row: "Brings the app that runs this session to the front"
    var showOwnerAppHint: String { get }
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
    case actionOnlyWithArm
    case actionExpects(got: String)
    /// `got` nil: nothing after "hold".
    case holdExpects(got: String?)
    case holdDuration(got: String)
    case holdClock(got: String)
    /// `got` nil: nothing after "config".
    case configExpects(got: String?)
    /// A setting name or value refused by `ConfigKey`.
    case config(ConfigError)
}
