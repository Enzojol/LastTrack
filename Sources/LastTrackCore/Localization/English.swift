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
    public let standbyInvite = "Start a coding agent and it shows up here."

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

    public func privilegeInstallProblem(_ problem: PrivilegeInstallProblem) -> String {
        switch problem {
        case .invalidUserName(let name):
            "The permission could not be installed: the account name “\(name)” cannot go in a sudoers rule."
        case .invalidHomeFolder:
            "The permission could not be installed: the home folder path cannot go in a sudoers rule."
        case .ruleNotActive, .promptFailed, .unexpected: privilegeInstallDetail(problem)
        }
    }

    public func privilegeInstallDetail(_ problem: PrivilegeInstallProblem) -> String {
        let reason = switch problem {
        case .invalidUserName(let name):
            "the account name “\(name)” cannot go into the sudoers rule. Start it with a letter or “_”, then use only letters a–z and A–Z, digits, “_”, “-” and “.”, 255 characters at most. A name that starts with a capital and holds only capitals, digits and “_” (like “ADMIN”) is refused, and so are sudoers keywords such as “Defaults”."
        case .invalidHomeFolder:
            "the home folder path cannot be used: it must start with “/” and hold no straight apostrophe, no control character and no “.”, “..” or empty (“//”) part."
        case .ruleNotActive: "the rule was written, but sudo does not use it."
        case .promptFailed(let status): "the administrator prompt failed (exit \(status))."
        case .unexpected: "unexpected error, see the log."
        }
        return "The permission could not be installed: " + reason
    }

    public let olderRuleLine =
        "The permission from an earlier version also lets any app shut the Mac down without a password. Reinstall it to remove that."

    public let resetSleepHelp = "Opens the administrator prompt that resets SleepDisabled to 0"
    public let permissionNeededAccessibility = "Permission needed"
    public let cancelSleepAccessibility = "Cancel sleep"
    public let controlSocketUnavailable =
        "The \(cli) command is unavailable: the control socket could not be opened. Restart \(app)."
    public let loginItemRefusedLine =
        "Open at Login needs \(app) to stay in one place: move it to the Applications folder first."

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
        case .releasedTimeLimit: "paused: time limit reached"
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
    public let stuckReinstallAction = "Reinstall permission"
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

    public let consentRequested =
        "Automation permission requested: answer the dialog. Without it, the Mac will sleep instead of shutting down."
    public let consentDenied =
        "Automation permission denied: the Mac will sleep instead of shutting down. System Settings > Privacy & Security > Automation"
    public let consentNotGranted =
        "Automation permission not granted: the Mac will sleep instead of shutting down. System Settings > Privacy & Security > Automation"
    public let consentNotYetAskedNote =
        "Automation permission not granted yet: it is asked for when you arm the shutdown. Without it, the Mac sleeps instead of shutting down."
    public let consentDeniedNote =
        "Automation permission denied: the Mac will sleep instead of shutting down. To grant it: System Settings > Privacy & Security > Automation."

    // MARK: Countdown panel

    public func countdownTitle(pending: Bool) -> String { pending ? "Going to sleep" : "Shutting down" }

    public func countdownSpoken(secondsLeft: Int, pending: Bool) -> String {
        "\(pending ? "Sleeping" : "Shutting down") in \(secondsLeft) \(plural(secondsLeft, "second", "seconds"))"
    }

    public func countdownSubtitle(pending: Bool, dryRun: Bool) -> String {
        if pending { return "If the Mac is still on (an app refused to quit)." }
        return dryRun ? "Every agent is done. Dry run: nothing will shut down." : "Every agent is done."
    }

    public func countdownCancelAccessibility(pending: Bool) -> String { pending ? "Cancel sleep" : "Cancel shutdown" }

    // MARK: CLI help

    public let helpSummary = "see the coding agents at work (Claude Code, Codex and others) and drive \(app)."
    public let helpUsageTitle = "USAGE"
    public let helpCommands = [
        HelpEntry("status [--json]", ["app state, switches, power, agents at work"]),
        HelpEntry("agents [--json]", ["agents at work only (and sessions waiting for you)"]),
        HelpEntry("awake on|off [--always]", [
            "stay awake with the lid closed; --always: even with no agent",
            "(off sets the scope back to “while agents work”)",
        ]),
        HelpEntry("awake idle on|off", ["prevent idle sleep while agents work (on by default,", "needs no permission)"]),
        HelpEntry("shutdown arm [--grace <seconds>] [--action shutdown|sleep]", [
            "when the last agent is done, run the saved end action (shut",
            "down unless changed); --action picks it and saves it",
        ]),
        HelpEntry("shutdown disarm", ["disarm the shutdown"]),
        HelpEntry("shutdown cancel", ["cancel a running countdown (and disarm)"]),
        HelpEntry("hold on|off", ["keep the Mac awake with no agent, until turned off"]),
        HelpEntry("hold for <duration>", ["for a while: 30m, 2h, 1h30m (up to 24h)"]),
        HelpEntry("hold until <HH:MM>", ["until that time, today or tomorrow"]),
        HelpEntry("config list [--json]", ["every setting and its value"]),
        HelpEntry("config get <key> [--json]", ["one setting"]),
        HelpEntry("config set <key> <value>", ["change a setting (same rules as the Settings window)"]),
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
        HelpEntry("--action", [
            "what the switch does at zero: shutdown or sleep. It becomes the setting;",
            "without it, the saved setting is used.",
        ]),
        HelpEntry("--timeout", ["give up waiting after this many seconds (exit 1)."]),
        HelpEntry("--dry-run", [
            "talk to an instance started with \(LastTrackVersion.appExecutableName) --dry-run (its own socket), never",
            "to the installed app; with no dry-run instance, exit 1. Also \(DryRun.environmentKey)=1.",
            "In a dry run, \(LastTrackPaths.supportDirectoryOverrideKey) names that instance’s folder.",
        ]),
    ]
    public let helpSections = [
        HelpSection("WITHOUT THE APP", [
            "status, agents and wait work on their own: they read the agents’ state themselves and",
            "show “app not running”. Switches need the app, which is started if it is installed in",
            "~/Applications. doctor without the app shows only what the CLI knows. config list and",
            "config get read the settings file; config set needs the app.",
        ]),
        HelpSection("LANGUAGE", [
            "The first of your preferred languages that \(app) speaks (English, French), else English.",
            "To choose: \(Language.environmentKey)=en|fr for one command, or for the app and the CLI alike:",
            "defaults write \(LastTrackVersion.bundleIdentifier) \(Language.defaultsKey) fr   (defaults delete to undo)",
        ]),
        HelpSection("CAUTION", [
            "shutdown arm really shuts the Mac down after the last agent. Arm it only when asked to.",
            "hold keeps the Mac awake until it ends, agents or not.",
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
    public let rowEndActionSleep = "Sleep"
    public let rowLidClosed = "Lid closed"
    public let rowIdleSleep = "Idle sleep"
    public let rowPower = "Power"
    public let pendingFallbackHint = "to stop it: \(cli) shutdown cancel"
    public let nobodyAtWorkSentence = "Nobody at work."

    public func sessionCount(_ count: Int) -> String { "\(count) \(plural(count, "session", "sessions"))" }

    public let scanFailed = "sessions unreadable"

    public func uncertainSessions(_ count: Int) -> String {
        "\(count) \(plural(count, "session", "sessions")) in an unknown state (stuck, or a file format not recognized)"
    }

    public func shutdownHeldOff(_ reasons: String) -> String { "\(reasons): the shutdown waits" }
    public func sleepHeldOff(_ reasons: String) -> String { "\(reasons): sleep waits" }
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
        case .denied: "denied: the Mac sleeps instead of shutting down"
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
        case .actionOnlyWithArm: "--action only applies to “shutdown arm”."
        case .actionExpects(let got): "--action expects shutdown or sleep, not “\(got)”."
        case .holdExpects(nil): "“hold” expects on, off, for <duration> or until <HH:MM>."
        case .holdExpects(let got?): "“hold” expects on, off, for <duration> or until <HH:MM>, not “\(got)”."
        case .holdDuration(let got): "“hold for” expects a duration from 1m to 24h, such as 2h or 1h30m, not “\(got)”."
        case .holdClock(let got): "“hold until” expects a time such as 23:30, not “\(got)”."
        case .configExpects(nil): "“config” expects list, get or set."
        case .configExpects(let got?): "“config” expects list, get or set, not “\(got)”."
        case .config(let error): configProblem(error)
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
            ? "1 session in an unknown state (stuck on busy with nothing moving, or a file format not recognized): the shutdown waits, and this session does not count as an agent."
            : "\(count) sessions in an unknown state (stuck on busy with nothing moving, or a file format not recognized): the shutdown waits, and these sessions do not count as agents."
    }

    public let idlePreventedNote = "Idle sleep prevented: agents at work."
    public let idleOffNote = "Idle sleep is not prevented while agents work (setting off: \(cli) awake idle on)."

    public func skippedClaudeRootNote(path: String) -> String {
        "Not read: \(path), a Claude Code folder in a place macOS guards or outside your home folder. Its sessions are watched by their process only; to read it anyway, add it in Settings."
    }

    public func skippedCodexRootNote(path: String) -> String {
        "Not read: \(path), a Codex folder in a place macOS guards or outside your home folder. The Codex that uses it is watched by its process only."
    }

    public func bootResetMissingNote(path: String) -> String {
        "Reset at boot missing (\(path)): if the Mac shuts down while the lid-closed switch holds it awake, SleepDisabled stays at 1 until \(app) starts again. Reinstall the permission to add it."
    }

    public var olderRuleNote: String {
        "The sudoers rule from an earlier version also allows /sbin/shutdown -h now without a password, which \(app) no longer uses: any process of this account can turn the Mac off at once, without saving. Click “\(stuckReinstallAction)” in \(app) to remove it."
    }

    public var sudoersMissingNote: String {
        "Sudoers rule missing: “\(lidAwakeSwitchTitle)” will not work. Click “\(lidAwakeDetail(.needsPermission))” in \(app)."
    }

    public let notInstalledCopyNote =
        "This copy cannot be an Open at Login item: it runs from a build folder, a disk image or a translocated location. Move \(app) to the Applications folder."

    public func loginItemMissingNote(path: String) -> String {
        "Open at Login points at \(path), which no longer exists. Turn it on again to point it at this copy."
    }

    public func loginItemOtherCopyNote(path: String) -> String {
        "Open at Login points at another copy of \(app): \(path). Turn it on again to use this copy."
    }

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
        "\(app) wants to allow the lid-closed mode without asking for your password again."
    public let removePrompt = "\(app) wants to remove its permission for the lid-closed mode."

    // MARK: End action

    public func endActionSwitchTitle(_ action: EndAction) -> String {
        switch action {
        case .shutdown: shutdownSwitchTitle
        case .sleep: "Sleep when everyone is done"
        }
    }

    public func endActionSelectorLabel(_ action: EndAction) -> String {
        switch action {
        case .shutdown: "Shut Down"
        case .sleep: "Sleep"
        }
    }

    public func endActionName(_ action: EndAction) -> String {
        switch action {
        case .shutdown: "shut down"
        case .sleep: "sleep"
        }
    }

    public let endActionSelectorAccessibility = "End action"

    public func endActionDetail(_ display: ShutdownDisplay, action: EndAction) -> String {
        guard action == .sleep else { return shutdownDetail(display) }
        return switch display {
        case .disarmed: "off"
        case .waitingForAgent: "armed, waiting for an agent"
        case .armed(let grace): "armed, sleeps \(ElapsedFormatter.duration(seconds: grace)) after the last agent"
        case .countdown(let secondsLeft): "going to sleep in \(secondsLeft) s"
        }
    }

    public func waitingHoldEndActionDetail(remaining: String, grace: String, action: EndAction) -> String {
        guard action == .sleep else { return waitingHoldShutdownDetail(remaining: remaining, grace: grace) }
        return "armed, holding \(remaining) more for waiting sessions, then sleeps after \(grace)"
    }

    public func endActionArmedReminder(_ action: EndAction) -> String {
        switch action {
        case .shutdown: shutdownArmedReminder
        case .sleep: "The Mac will sleep after the last agent. To cancel: \(cli) shutdown disarm"
        }
    }

    public func sleepCountdownSubtitle(dryRun: Bool) -> String {
        dryRun ? "Every agent is done. Dry run: nothing will sleep." : "Every agent is done."
    }

    public let endActionLocked = "The end action cannot change during the countdown."
    public let notificationsNeedSettingsReply =
        "Turn notifications on in the Settings window the first time: macOS must be asked there."

    // MARK: Manual hold

    public let manualHoldBadge = "Keep awake"

    public func manualHoldAccessibility(remaining: String?) -> String {
        remaining.map { "keep awake, \($0) left" } ?? "keep awake until turned off"
    }

    public func manualHoldDetail(remaining: String?) -> String {
        remaining.map { "on, \($0) left" } ?? "on until turned off"
    }

    public let manualHoldOff = "off"
    public let rowManualHold = "Keep awake"
    public let manualHoldMenu = "Keep Awake"

    public func manualHoldForHours(_ hours: Int) -> String {
        "For \(hours) \(plural(hours, "Hour", "Hours"))"
    }

    public let manualHoldUntilTime = "Until a Time…"
    public let manualHoldUntilOff = "Until Turned Off"
    public let manualHoldStop = "Stop Keeping Awake"
    public let manualHoldClockPrompt = "Keep awake until"
    public let manualHoldClockConfirm = "Start"

    // MARK: Agents and rows

    public func agentKindBadge(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "CLAUDE"
        case .codex: "CODEX"
        case .other: "OTHER"
        }
    }

    public func agentKindMark(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "Claude"
        case .codex: "Codex"
        case .other: "Other"
        }
    }

    public func agentKindName(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .other: "other agent"
        }
    }

    public let processOnlyNote = "watched by its process"
    public func profileAccessibility(_ profile: String) -> String { "profile \(profile)" }
    public let showOwnerAppAction = "Show its app"
    public let noLimit = "no limit"
    public func lidCapNote(hours: Int) -> String { hours == 0 ? "no time limit" : "time limit \(hours) h" }
    public let displayHeldLine = "display kept on: agents at work"

    // MARK: Notifications

    public func notificationTitle(_ event: NotificationEvent) -> String {
        switch event {
        case .allAgentsFinished: "Every agent is done"
        case .sessionWaiting: "Waiting for you"
        case .lidHoldReleased: "Lid-closed hold released"
        case .endActionCancelled(.shutdown, _): "Shutdown held off"
        case .endActionCancelled(.sleep, _): "Sleep held off"
        }
    }

    public func notificationBody(_ event: NotificationEvent, name: String?) -> String {
        let delay = ElapsedFormatter.duration(seconds: Tunables.waitingNotificationDelay)
        let canSleep = "the Mac may sleep with the lid closed."
        let stopped = "the countdown stopped and the switch stays armed."
        return switch event {
        case .allAgentsFinished: "Nothing is at work any more."
        case .sessionWaiting:
            name.map { "A session in “\($0)” has been waiting for \(delay)." } ?? "A session has been waiting for \(delay)."
        case .lidHoldReleased(.battery(let percent?)): "Battery at \(percent)%: \(canSleep)"
        case .lidHoldReleased(.battery(nil)): "The battery cannot be read: \(canSleep)"
        case .lidHoldReleased(.thermal): "The Mac is too hot: \(canSleep)"
        case .lidHoldReleased(.timeLimit(let hours)): "The \(hours) h time limit was reached: \(canSleep)"
        case .endActionCancelled(_, .uncertainSession): "A session’s state is unknown: \(stopped)"
        case .endActionCancelled(_, .scanFailed): "The sessions cannot be read: \(stopped)"
        case .endActionCancelled(_, .sleepBlocked): "Sleep is still disabled on this Mac: it stays awake, and the switch is off."
        }
    }

    public let notificationHint = "Be notified when every agent is done."
    public let notificationHintAction = "Turn On"
    public let notificationHintDismiss = "Not Now"

    public func notificationAuthorizationStatus(_ authorization: NotificationAuthorization) -> String {
        switch authorization {
        case .notDetermined: "not asked yet: turning notifications on asks macOS"
        case .authorized: "allowed"
        case .denied: "refused by macOS: System Settings > Notifications"
        case .unavailable: "unavailable for this copy of the app"
        }
    }

    public let notificationsRefusedLine =
        "macOS refused notifications for \(app). To allow them: System Settings > Notifications."
    public let rowNotifications = "Notifications"

    // MARK: Settings window and config

    public let settingsMenuItem = "Settings…"
    public let settingsWindowTitle = "\(app) Settings"

    public func configSectionTitle(_ section: ConfigSection) -> String {
        switch section {
        case .endAction: "WHEN EVERYONE IS DONE"
        case .power: "SLEEP AND POWER"
        case .notifications: "NOTIFICATIONS"
        case .agents: "AGENTS"
        case .general: "GENERAL"
        }
    }

    public func configTitle(_ key: ConfigKey) -> String {
        switch key {
        case .endAction: "When everyone is done"
        case .grace: "Wait before the countdown"
        case .batteryFloor: "Battery floor"
        case .waitingPatience: "Patience with waiting sessions"
        case .lidHoldCapHours: "Lid-closed time limit"
        case .keepAwakeWhileWorking: idleSleepSettingName
        case .keepDisplayOn: "Keep the display on while agents work"
        case .lockOnLidClose: "Lock the screen when the lid closes"
        case .countdownSound: "Countdown sound"
        case .notifications: "Notifications"
        case .notifyAllDone: "Every agent is done"
        case .notifyWaiting: "A session waits for you"
        case .notifyLidReleased: "The lid-closed hold is released"
        case .notifyEndActionCancelled: "A guard stops the countdown"
        case .notificationsHideNames: "Hide project names"
        case .customAgentNames: "Other agent commands"
        case .extraClaudeRoots: "Other Claude Code folders"
        case .language: "Language"
        }
    }

    public let endActionRowLabel = "Action"

    public func configHelp(_ key: ConfigKey) -> String? {
        switch key {
        case .grace: "Time with no agent at work before the 60 s countdown starts."
        case .batteryFloor: "On battery under this charge, nothing is kept awake (percent)."
        case .waitingPatience: "How long a session waiting for you still counts as work."
        case .lidHoldCapHours: "A lid-closed hold ends after this many hours (0: no limit)."
        case .keepDisplayOn: "Only while the lid is open."
        case .lockOnLidClose: "While the lid-closed hold is on and no external display is connected."
        case .notifications: "macOS asks for permission the first time you turn this on."
        case .customAgentNames: "Command names to watch by their process, beside the built-in list."
        case .extraClaudeRoots: "Folders used with CLAUDE_CONFIG_DIR, up to \(Settings.maxExtraClaudeRoots)."
        case .endAction, .keepAwakeWhileWorking, .countdownSound, .notifyAllDone, .notifyWaiting, .notifyLidReleased,
             .notifyEndActionCancelled, .notificationsHideNames, .language:
            nil
        }
    }

    public func configValueText(_ key: ConfigKey, _ value: ConfigValue) -> String {
        switch (key, value) {
        case (_, .bool(let on)): on ? settingOn : settingOff
        case (.endAction, .text(let raw)): EndAction(rawValue: raw).map(endActionName) ?? raw
        case (.language, .text(let raw)): languageChoiceName(Language(rawValue: raw))
        case (.grace, .number(let seconds)), (.waitingPatience, .number(let seconds)): ElapsedFormatter.duration(seconds: seconds)
        case (.batteryFloor, .number(let percent)): "\(Int(percent))%"
        case (.lidHoldCapHours, .number(let hours)): hours == 0 ? noLimit : "\(Int(hours)) h"
        case (_, .list(let entries)): entries.isEmpty ? listEmpty : entries.joined(separator: ", ")
        default: value.cliText
        }
    }

    public func languageChoiceName(_ language: Language?) -> String {
        switch language {
        case nil: "System"
        case .english: "English"
        case .french: "Français"
        }
    }

    public let listEmpty = "none"
    public let addEntry = "Add"
    public let removeEntry = "Remove"

    public func configProblem(_ error: ConfigError) -> String {
        func number(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
        return switch error {
        case .unknownKey(let key): "Unknown setting: \(key). The list: \(cli) config list."
        case .expectsOnOff(let key): "“\(key.rawValue)” expects on or off."
        case .expectsNumber(let key, let min, let max) where key.kind.isSeconds:
            "“\(key.rawValue)” expects a whole number of seconds from \(number(min)) to \(number(max))."
        case .expectsNumber(let key, let min, let max):
            "“\(key.rawValue)” expects a whole number from \(number(min)) to \(number(max))."
        case .expectsChoice(let key, let choices): "“\(key.rawValue)” expects one of: \(choices.joined(separator: ", "))."
        case .tooManyEntries(let key, let max): "“\(key.rawValue)” takes at most \(max) entries."
        case .invalidEntry(.extraClaudeRoots, let entry): "“\(entry)” is not a folder path: it must start with / or ~/."
        case .invalidEntry(let key, let entry):
            "“\(key.rawValue)”: “\(entry)” is not a command name (letters, digits and . _ + -)."
        }
    }

    public func configListTitle(running: Bool) -> String {
        running ? "\(app) · settings" : "\(app) · settings (app not running, read from the settings file)"
    }

    public func notImplementedYet(_ what: String) -> String { "not implemented yet: \(what)." }

    // MARK: Doctor additions

    public let rowClaudeRoots = "Claude Code folders"
    public let rowPasswordAfterSleep = "Password after sleep"

    public func passwordAfterSleep(_ immediately: Bool?) -> String {
        switch immediately {
        case true?: "asked at once"
        case false?: "asked after a delay"
        case nil: "unknown"
        }
    }

    public let lockWithoutPasswordNote =
        "“Lock the screen when the lid closes” is on, but macOS waits before asking for the password after sleep. To ask at once: System Settings > Lock Screen."

    // MARK: Interface additions

    public func uncertainDisplayLine(_ count: Int, action: EndAction) -> String {
        let waits = action == .sleep ? "sleep waits" : "the shutdown waits"
        return "\(count) \(plural(count, "session", "sessions")) in an unknown state: \(plural(count, "keeps", "keep")) nothing awake, \(waits)"
    }

    public func configEntryPlaceholder(_ key: ConfigKey) -> String {
        key == .extraClaudeRoots ? "folder path" : "command name"
    }

    public let manualHoldPreventsSleepLine = "idle sleep prevented: kept awake by hand"
    public let showOwnerAppHint = "Brings the app that runs this session to the front"
}
