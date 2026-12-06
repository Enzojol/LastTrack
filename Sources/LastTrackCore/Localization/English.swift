import Foundation

private let app = LastTrackVersion.appName
private let cli = LastTrackVersion.cliName

/// English, the base language. Short and plain, as a native macOS utility words things: sentence
/// case for labels and states, title case for menu items, typographic quotes and apostrophes.
public struct English: Localization {
    public init() {}

    /// English plural: singular for exactly one.
    private func plural(_ count: Int, _ one: String, _ other: String) -> String {
        count == 1 ? one : other
    }

    // MARK: Shared

    public func colon(_ head: String) -> String { "\(head): " }
    public let settingOn = "on"
    public let settingOff = "off"
    public let yes = "yes"
    public let no = "no"

    // MARK: Popover

    public let shutdownSwitchTitle = "Shut down when everyone is done"
    public let lidAwakeSwitchTitle = "Stay awake with the lid closed"
    public let keepAwakeMenuItem = "Prevent Sleep While Agents Work"
    public let launchAtLoginMenuItem = "Open at Login"
    public let quitMenuItem = "Quit"
    public let cancel = "Cancel"
    public let agentsSection = "AT WORK"
    public let waitingSection = "WAITING"
    public let switchesSection = "SWITCHES"
    public let dryRunBadge = "DRY RUN"

    public func sectionAccessibility(_ title: String, dryRun: Bool) -> String {
        dryRun ? "\(title.lowercased()), dry run" : title.lowercased()
    }

    public let menuAccessibility = "\(app) menu"
    public let nobodyAtWork = "Nobody at work"
    public let standbyCanSleep = "The Mac can sleep."
    public let standbyInvite = "Start a Claude Code session and it plays here."

    public func agentsAtWork(_ count: Int) -> String {
        "\(count) \(plural(count, "agent", "agents")) at work"
    }

    public func waitingHoldHeadline(sessions: Int, remaining: String) -> String {
        "Nobody at work · \(sessions) \(plural(sessions, "session", "sessions")) waiting (\(remaining) left)"
    }

    public let waitingForYou = "waiting for you"

    public func moreChildren(_ count: Int) -> String { "+ \(count) more" }

    public func moreChildrenAccessibility(_ count: Int) -> String {
        "and \(count) more \(plural(count, "agent", "agents"))"
    }

    public let suspended = "suspended"

    public func backgroundCommands(_ count: Int) -> String {
        "\(count) background \(plural(count, "command", "commands"))"
    }

    public func idleCommands(_ count: Int) -> String {
        "\(count) idle \(plural(count, "command", "commands")) (ignored for sleep)"
    }

    public func workingFor(_ elapsed: String) -> String { "working for \(elapsed)" }
    public func idleFor(_ elapsed: String) -> String { "idle for \(elapsed)" }
    public func childAccessibility(name: String, elapsed: String) -> String { "\(name), running for \(elapsed)" }
    public func waitingAccessibility(name: String, elapsed: String) -> String { "\(name), waiting for you, \(elapsed)" }

    public func powerSummary(onBattery: Bool, percent: Int?, unreadable: Bool, thermal: ThermalLevel) -> String {
        var parts = [onBattery ? "Battery" : "Power adapter"]
        if let percent {
            parts.append("\(percent)%")
        } else if unreadable {
            parts.append("charge unreadable")
        }
        let temperature = switch thermal {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "high"
        case .critical: "critical"
        }
        parts.append("temperature \(temperature)")
        return parts.joined(separator: " · ")
    }

    public func powerAccessibility(_ summary: String) -> String { "Power: \(summary)" }

    public func barAccessibility(symbol: BarSymbol, count: Int?) -> String {
        let meaning = switch symbol {
        case .idle: "nobody at work"
        case .working: "agents at work"
        case .shutdownArmed: "shutdown armed"
        case .heldAwake: "staying awake with the lid closed"
        }
        guard let count else { return "\(app), \(meaning)" }
        return "\(app), \(count) \(plural(count, "agent", "agents")), \(meaning)"
    }

    public let permissionPromptHelp = "Opens the administrator prompt that grants the permission"
    public let resetSleepHelp = "Opens the administrator prompt that resets SleepDisabled to 0"
    public let permissionNeededAccessibility = "Permission needed"
    public let cancelSleepAccessibility = "Cancel sleep"
    public let controlSocketUnavailable =
        "The \(cli) command is unavailable: the control socket could not be opened. Restart \(app)."

    // MARK: Lid-closed switch

    public func lidAwakeDetail(_ state: LidAwakeState) -> String {
        switch state {
        case .off: "off"
        case .needsPermission: "permission needed"
        case .ready: "ready, no agents"
        case .holding: "on"
        case .releasedBattery(let percent?): "paused: battery at \(percent)%"
        case .releasedBattery(nil): "paused: battery unreadable"
        case .releasedThermal: "paused: Mac too hot"
        }
    }

    public let lidAwakeAlwaysSuffix = "always"

    public func lidScope(_ scope: LidAwakeScope) -> String {
        switch scope {
        case .agents: "while agents work"
        case .always: "always"
        }
    }

    public let stuckLine = "The Mac can’t sleep (SleepDisabled=1)"
    public let stuckResetAction = "Restore sleep"
    public let stuckReinstallAction = "reinstall permission"
    public var stuckDoctorNote: String {
        "\(stuckLine): \(app) set it to 1, but the sudoers rule no longer answers to reset it to 0. Open \(app) and click “\(stuckResetAction)”."
    }

    public func sleepDisabledProblem(_ problem: SleepDisabledProblem) -> String {
        switch problem {
        case .stuck: stuckLine
        case .releaseDidNotTake(let retryIn): "SleepDisabled still reads 1 after the reset: trying again in \(retryIn) s"
        case .commandFailed(let retryIn): "the pmset command failed: trying again in \(retryIn) s"
        }
    }

    // MARK: Idle sleep

    public func idleSleepDetail(_ state: IdleAwakeState) -> String {
        switch state {
        case .off: "setting off: idle sleep can still happen while agents work"
        case .ready: "idle sleep allowed: no agents"
        case .holding: "idle sleep prevented: agents at work"
        case .releasedBattery(let percent?): "idle sleep allowed: battery at \(percent)%"
        case .releasedBattery(nil): "idle sleep allowed: battery unreadable"
        case .releasedThermal: "idle sleep allowed: Mac too hot"
        }
    }

    public let idleSleepSettingName = "Prevent sleep while agents work"

    // MARK: Shutdown switch

    public func shutdownDetail(_ display: ShutdownDisplay) -> String {
        switch display {
        case .disarmed: "off"
        case .waitingForAgent: "armed, waiting for an agent"
        case .armed(let grace): "armed, shuts down \(ElapsedFormatter.duration(seconds: grace)) after the last agent"
        case .countdown(let secondsLeft): "shutting down in \(secondsLeft) s"
        }
    }

    public func waitingHoldShutdownDetail(remaining: String, grace: String) -> String {
        "armed, holding \(remaining) more for waiting sessions, then shuts down after \(grace)"
    }

    public func pendingSleepDetail(secondsLeft: Int, resetFailed: Bool) -> String {
        "sleeping in \(secondsLeft) s if the Mac is still on" + (resetFailed ? " (SleepDisabled could not be reset to 0)" : "")
    }

    public let consentRequested = "Automation permission requested: answer the dialog"
    public let consentDenied =
        "Automation permission denied: the Mac will sleep instead (forced shutdown if the sudoers rule is installed). System Settings > Privacy & Security > Automation"
    public let consentNotYetAskedNote =
        "Automation permission not granted yet: it is asked for when you arm the shutdown. Without it, the Mac sleeps instead (forced shutdown if the sudoers rule is installed)."
    public let consentDeniedNote =
        "Automation permission denied: the shutdown will put the Mac to sleep instead (forced shutdown if the sudoers rule is installed). To grant it: System Settings > Privacy & Security > Automation."

    // MARK: Countdown panel

    public func countdownTitle(pending: Bool) -> String { pending ? "GOING TO SLEEP" : "SHUTTING DOWN" }

    public func countdownSpoken(secondsLeft: Int, pending: Bool) -> String {
        "\(pending ? "Sleeping" : "Shutting down") in \(secondsLeft) \(plural(secondsLeft, "second", "seconds"))"
    }

    public func countdownSubtitle(pending: Bool, dryRun: Bool) -> String {
        if pending { return "If the Mac is still on (an app refused to quit)." }
        return dryRun ? "Every agent is done. Dry run: nothing will shut down." : "Every agent is done."
    }

    public func countdownCancelAccessibility(pending: Bool) -> String { pending ? "Cancel sleep" : "Cancel shutdown" }

    // MARK: CLI help

    public let helpSummary = "see the Claude Code agents at work and drive \(app)."
    public let helpUsageTitle = "USAGE"
    public let helpCommands = [
        HelpEntry("status [--json]", ["app state, switches, power, agents at work"]),
        HelpEntry("agents [--json]", ["agents at work only (and sessions waiting for you)"]),
        HelpEntry("awake on|off [--always]", [
            "stay awake with the lid closed; --always: even with no agent",
            "(off sets the scope back to “while agents work”)",
        ]),
        HelpEntry("awake idle on|off", ["prevent idle sleep while agents work (on by default,", "needs no permission)"]),
        HelpEntry("shutdown arm [--grace <seconds>]", ["shut the Mac down when the last agent is done"]),
        HelpEntry("shutdown disarm", ["disarm the shutdown"]),
        HelpEntry("shutdown cancel", ["cancel a running countdown (and disarm)"]),
        HelpEntry("wait [--timeout <seconds>]", ["wait until no work is left (exit 0)"]),
        HelpEntry("doctor [--json]", ["sudoers rule, Apple event, login item, versions"]),
        HelpEntry("--version"),
        HelpEntry("--help"),
    ]
    public let helpOptionsTitle = "OPTIONS"
    public let helpOptions = [
        HelpEntry("--json", [
            "one stable JSON line on standard output (status, agents, switches, doctor).",
            "Switches answer with the same JSON as status. Keys, codes and text do not change",
            "with the language.",
        ]),
        HelpEntry("--grace", ["time with no agent before the 60 s countdown (0 to 3600, default 120)."]),
        HelpEntry("--timeout", ["give up waiting after this many seconds (exit 1)."]),
        HelpEntry("--dry-run", [
            "talk to an instance started with \(LastTrackVersion.appExecutableName) --dry-run (its own socket), never",
            "to the installed app; with no dry-run instance, exit 1. Also \(DryRun.environmentKey)=1.",
            "In a dry run, \(LastTrackPaths.supportDirectoryOverrideKey) names that instance’s folder.",
        ]),
    ]
    public let helpSections = [
        HelpSection("WITHOUT THE APP", [
            "status, agents and wait work on their own: they read Claude Code’s state themselves and",
            "show “app not running”. Switches need the app, which is started if it is installed in",
            "~/Applications. doctor without the app shows only what the CLI knows.",
        ]),
        HelpSection("LANGUAGE", [
            "The first of your preferred languages that \(app) speaks (English, French), else English.",
            "To choose: \(Language.environmentKey)=en|fr for one command, or for the app and the CLI alike:",
            "defaults write \(LastTrackVersion.bundleIdentifier) \(Language.defaultsKey) fr   (defaults delete to undo)",
        ]),
        HelpSection("CAUTION", [
            "shutdown arm really shuts the Mac down after the last agent. Arm it only when asked to.",
            "wait also counts the session that runs it: started from an agent, it does not return",
            "while that agent works.",
        ]),
        HelpSection("EXIT CODES", [
            "0  ok",
            "1  app unreachable (switches, doctor), or wait timed out",
            "2  bad usage",
            "3  refused (for example a missing permission)",
            "4  switch timed out: the request may have been applied (the state read afterwards is",
            "   shown, or “unknown state”)",
        ]),
    ]
    public let shortUsageLead = "usage:"

    // MARK: CLI status

    public func statusTitle(running: Bool) -> String {
        running ? "\(app) · app running" : "\(app) · app not running (local scan, switches unavailable)"
    }

    public let rowWork = "Work"
    public let rowWarning = "Warning"
    public let rowShutdown = "Shutdown"
    public let rowLidClosed = "Lid closed"
    public let rowIdleSleep = "Idle sleep"
    public let rowPower = "Power"
    public let pendingFallbackHint = "to stop it: \(cli) shutdown cancel"
    public let nobodyAtWorkSentence = "Nobody at work."

    public func sessionCount(_ count: Int) -> String { "\(count) \(plural(count, "session", "sessions"))" }

    public let scanFailed = "sessions unreadable"

    public func uncertainSessions(_ count: Int) -> String {
        "\(count) \(plural(count, "session", "sessions")) in an unknown state (unrecognized session format?)"
    }

    public func shutdownHeldOff(_ reasons: String) -> String { "\(reasons): the shutdown waits" }
    public func unknownState(_ title: String) -> String { "\(title): unknown state." }

    public let shutdownArmedReminder = "The Mac will shut down after the last agent. To cancel: \(cli) shutdown disarm"

    public func graceIgnored(kept: String, requested: Int) -> String {
        "already armed (grace \(kept)), --grace \(requested) ignored"
    }

    public let dryRunSuffix = " (dry run)"

    // MARK: CLI doctor

    public let doctorTitle = "\(app) · diagnostics"
    public let doctorOfflineTitle = "\(app) · diagnostics (app unreachable)"
    public let rowSudoersRule = "Sudoers rule"
    public let rowAppleEvent = "Apple event"
    public let rowLoginItem = "Open at login"
    public let rowSleepBlockedByUs = "Sleep blocked by us"
    public let rowBootReset = "Reset at boot"
    public let rowDryRun = "Dry run"
    public let rowAppVersion = "App version"
    public let rowCLIVersion = "CLI version"
    public let rowApp = "App"
    public let noSession = "no session"
    public let versionsDiffer = "the app and the CLI are different versions"
    public let appNotRunning = "not running"
    public let startAppForMore = "Start the app to see the sudoers rule, the Apple event and the login item."

    public func privilegeStatus(_ status: PrivilegeStatus) -> String {
        switch status {
        case .installed: "installed"
        case .missing: "missing"
        case .unknown: "unknown"
        }
    }

    public func bootReset(installed: Bool) -> String { installed ? "installed" : "missing" }

    public func appleEventStatus(_ permission: AppleEventPermission) -> String {
        switch permission {
        case .granted: "granted"
        case .denied: "denied: the Mac sleeps instead (forced shutdown with the sudoers rule)"
        case .wouldPrompt: "not granted yet: asked for when you arm the shutdown"
        case .unknown: "unknown"
        }
    }

    public func loginItemStatus(_ status: LoginItemStatus) -> String {
        switch status {
        case .enabled: "on"
        case .disabled: "off"
        case .unknown: "unknown"
        }
    }

    // MARK: CLI errors

    public func usageProblem(_ problem: UsageProblem) -> String {
        switch problem {
        case .noCommand: "No command."
        case .alwaysWithIdle: "--always does not apply to “awake idle”."
        case .idleExpectsOnOff(nil): "“awake idle” expects on or off."
        case .idleExpectsOnOff(let got?): "“awake idle” expects on or off, not “\(got)”."
        case .extraArguments(let command, let extra): "Too many arguments for “\(command)”: \(extra)."
        case .alwaysOnlyWithOn: "--always only applies to “awake on”."
        case .awakeExpectsOnOff(let got): "“awake” expects on or off, not “\(got)”."
        case .graceOnlyWithArm: "--grace only applies to “shutdown arm”."
        case .shutdownExpectsAction(let got): "“shutdown” expects arm, disarm or cancel, not “\(got)”."
        case .unknownCommand(let name): "Unknown command: \(name)."
        case .graceRange(let min, let max): "--grace expects a number of seconds from \(min) to \(max)."
        case .timeoutNotPositive: "--timeout expects a positive number of seconds."
        case .missingValue(let option): "\(option) expects a value."
        case .unknownOption(let command, let option): "Unknown option for “\(command)”: \(option)."
        case .missingArgument(let command): "“\(command)” expects one more argument."
        }
    }

    public let dryRunFlagMismatch = "--dry-run given but the CLI targets the real app, nothing sent."
    public let unexpectedReplyScanningLocally = "unexpected reply from the app, scanning locally instead."
    public let badReplyScanningLocally = "the app does not answer properly, scanning locally instead."
    public let waitDone = "Nobody at work any more."
    public let waitTimedOut = "timed out, work is still going on."
    public let answeredByDryRun = "warning: the instance that answered is a dry run: nothing really changed."

    public func warning(_ text: String) -> String { "Warning: \(text)" }

    public let timedOutCurrentState = "timed out, the request may have been applied. Current state:"
    public let timedOutUnknownState = "timed out, state unknown, the request may have been applied."
    public let noDryRunInstance = "no dry-run instance is running (\(LastTrackVersion.appExecutableName) --dry-run)."
    public let appNotInstalled = "the app is not running and is not installed in ~/Applications."
    public let appLaunchedNoAnswer = "the app was started but does not answer."
    public let appTimedOut = "the app does not answer (timed out)."
    public let appUnreadableReply = "unreadable reply from the app."
    public let appUnreachable = "the app is unreachable."
    public let appUnexpectedReply = "unexpected reply from the app."
    public let jsonWriteFailed = "could not write the JSON."

    // MARK: Control replies

    public let requestTooLong = "Request too long."
    public let requestIncomplete = "Incomplete request: timed out."
    public let requestInvalid = "Invalid request."
    public let replyUnreadable = "Unreadable reply."
    public let unknownRequest = "Unknown request."
    public let appQuitting = "\(app) is quitting."
    public var permissionMissingReply: String {
        "The permission rule is not installed: open \(app) and click “\(lidAwakeDetail(.needsPermission))”."
    }
    public let dryRunRequiredReply = "This command is meant for a dry-run instance, but this one runs for real: nothing changed."

    // MARK: Doctor notes

    public let dryRunNote = "Dry run: no system action is carried out, everything is written to the log."
    public let dryRunSudoersNote = "The sudoers rule is not checked in a dry run (it is assumed to be installed)."
    public let scanFailedNote = "Cannot read the sessions (~/.claude/sessions): the shutdown waits as long as this lasts."

    public func uncertainNote(_ count: Int) -> String {
        count == 1
            ? "Unrecognized session format or unknown state for 1 Claude Code session: the shutdown waits, and this session does not count as an agent."
            : "Unrecognized session format or unknown state for \(count) Claude Code sessions: the shutdown waits, and these sessions do not count as agents."
    }

    public let idlePreventedNote = "Idle sleep prevented: agents at work."
    public let idleOffNote = "Idle sleep is not prevented while agents work (setting off: \(cli) awake idle on)."

    public func bootResetMissingNote(path: String) -> String {
        "Reset at boot missing (\(path)): if the Mac shuts down while the lid-closed switch holds it awake, SleepDisabled stays at 1 until \(app) starts again. Reinstall the permission to add it."
    }

    public var sudoersMissingNote: String {
        "Sudoers rule missing: “\(lidAwakeSwitchTitle)” and the forced shutdown will not work. Click “\(lidAwakeDetail(.needsPermission))” in \(app)."
    }

    public let notInstalledCopyNote = "This copy is not running from ~/Applications/\(app).app."

    // MARK: Uninstall cleanup

    public let stillRunning = "\(app) is still running: quit it before cleaning up."
    public func ruleKept(_ path: String) -> String { "Sudoers rule kept: \(path)" }
    public func bootResetKept(_ path: String) -> String { "Reset at boot kept: \(path)" }

    public func adminWindowWillOpen(removing first: String, and second: String) -> String {
        "An administrator window will open to remove \(first) and \(second)."
    }

    public let removalCancelled = "Removal cancelled: the sudoers rule stays in place."
    public let resetByHand = "SleepDisabled could not be reset to 0. Do it by hand: sudo pmset -a disablesleep 0"

    // MARK: System

    public let installPrompt =
        "\(app) wants to allow the lid-closed mode and the automatic shutdown without asking for your password again."
    public let removePrompt = "\(app) wants to remove its permission for the lid-closed mode and the automatic shutdown."
}
