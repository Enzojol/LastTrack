import LastTrackCore
import Foundation

/// Human output of the CLI, in the current language (`Language.current`). Pure: takes reports,
/// returns text. The column layout is computed, so a translation only supplies the words.
enum CLIRender {
    private static var t: any Localization { L10n.current }
    private static let cli = LastTrackVersion.cliName

    /// `lasttrack --help`.
    static var help: String {
        var lines = [t.colon(cli) + t.helpSummary, "", t.helpUsageTitle]
        // Descriptions start in one column; a usage too long for it puts them on the next lines.
        let prefix = "  \(cli) "
        let column = prefix.count + 23
        for entry in t.helpCommands {
            let head = prefix + entry.usage
            var description = entry.lines[...]
            if let first = description.first, head.count + 2 <= column {
                lines.append(head.padding(toLength: column, withPad: " ", startingAt: 0) + first)
                description = description.dropFirst()
            } else {
                lines.append(head)
            }
            lines += description.map { String(repeating: " ", count: column) + $0 }
        }
        lines += ["", t.helpOptionsTitle]
        let optionColumn = 2 + (t.helpOptions.map(\.usage.count).max() ?? 0) + 2
        for option in t.helpOptions {
            for (index, line) in option.lines.enumerated() {
                let head = index == 0 ? "  " + option.usage : ""
                lines.append(head.padding(toLength: optionColumn, withPad: " ", startingAt: 0) + line)
            }
        }
        for section in t.helpSections {
            lines += ["", section.title] + section.lines.map { "  " + $0 }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// After a usage error.
    static var shortUsage: String {
        let lead = "\(t.shortUsageLead) \(cli) "
        let pad = String(repeating: " ", count: lead.count)
        return [
            lead + "status [--json] | agents [--json] | awake on|off [--always]",
            pad + "| awake idle on|off",
            pad + "| shutdown arm [--grace <s>] [--action shutdown|sleep] | disarm | cancel",
            pad + "| hold on|off | hold for <duration> | hold until <HH:MM>",
            pad + "| config list | config get <key> | config set <key> <value>",
            pad + "| wait [--timeout <s>] | doctor [--json] | --version | --help",
            pad + "[--dry-run]",
        ].joined(separator: "\n") + "\n"
    }

    // MARK: Status

    static func status(_ report: StatusReport) -> String {
        var lines: [String] = []
        let running = report.app == .running
        var title = t.statusTitle(running: running)
        if report.dryRun == true { title += " · \(t.dryRunBadge.lowercased())" }
        lines.append(title)
        lines.append("")

        var rows: [(String, String)] = [(t.rowWork, workLine(report))]
        if let health = scanHealth(report.work, action: report.shutdown?.wordedAction ?? .shutdown) { rows.append((t.rowWarning, health)) }
        if let shutdown = report.shutdown {
            let cancel = shutdown.pendingFallback == nil ? "" : " · \(t.pendingFallbackHint)"
            rows.append((shutdown.wordedAction == .sleep ? t.rowEndActionSleep : t.rowShutdown, shutdown.detail + cancel))
            // Armed to shut down, but the permission the graceful request needs is missing: say so.
            if shutdown.endAction == .shutdown, shutdown.willSleep, shutdown.state != "disarmed" {
                rows.append((t.rowWarning, AutomationConsent.notGrantedWarning))
            }
        }
        // Only while it runs: an "off" row on every status would be noise.
        if let hold = report.manualHold, hold.active { rows.append((t.rowManualHold, hold.detail)) }
        if let lid = report.lidAwake {
            rows.append((t.rowLidClosed, lidLine(lid)))
            if let problem = lid.problem { rows.append((t.rowWarning, problem)) }
        }
        if let idle = report.idleSleep {
            var line = idleSleepLine(idle)
            if report.display?.held == true { line += " · " + t.displayHeldLine }
            rows.append((t.rowIdleSleep, line))
        }
        if let power = report.power { rows.append((t.rowPower, power.summary)) }
        lines += aligned(rows)

        lines += agentLines(report)
        return lines.joined(separator: "\n") + "\n"
    }

    static func agents(_ report: StatusReport) -> String {
        let body = agentLines(report)
        if body.isEmpty { return t.nobodyAtWorkSentence + "\n" }
        // The lists start with a blank separator line; an agents-only view does not need it.
        return body.dropFirst().joined(separator: "\n") + "\n"
    }

    private static func workLine(_ report: StatusReport) -> String {
        let count = report.work.agentCount
        if count == 0, report.work.present, let left = report.work.waitingHoldSeconds, report.work.waitingCount > 0 {
            return WaitingHold.headline(waitingSessions: report.work.waitingCount, secondsLeft: left)
        }
        guard count > 0 else { return t.nobodyAtWork }
        return "\(t.agentsAtWork(count)) · \(t.sessionCount(report.work.sessionCount))"
    }

    /// Why the shutdown may be held off although nobody is listed, nil when the scan is clean.
    static func scanHealth(_ work: StatusReport.Work, action: EndAction = .shutdown) -> String? {
        var parts: [String] = []
        if work.scanFailed { parts.append(t.scanFailed) }
        if work.uncertainCount > 0 { parts.append(t.uncertainSessions(work.uncertainCount)) }
        guard !parts.isEmpty else { return nil }
        let reasons = parts.joined(separator: " · ")
        return action == .sleep ? t.sleepHeldOff(reasons) : t.shutdownHeldOff(reasons)
    }

    /// The lid row: the state, then, while the switch is on, its scope and its time limit.
    private static func lidLine(_ lid: StatusReport.LidAwake) -> String {
        guard lid.enabled else { return lid.detail }
        return "\(lid.detail) · \(t.lidScope(lid.scope)) · \(t.lidCapNote(hours: lid.capHours))"
    }

    /// The line for the idle-sleep state of a report.
    static func idleSleepLine(_ idle: StatusReport.IdleSleep) -> String {
        idle.detail
    }

    private struct Row {
        var label: String
        var elapsed: String
        var detail: String?
    }

    /// Working sessions with their children, then waiting sessions. Empty when there is nothing
    /// to list; otherwise the first line is blank.
    private static func agentLines(_ report: StatusReport) -> [String] {
        var working: [Row] = []
        // As the panel does: the tool on each row once more than one is present, the profile once
        // sessions come from more than one Claude Code folder.
        let tools = Set(report.sessions.map(\.tool) + report.waiting.map(\.tool))
        let profiles = Set(report.sessions.compactMap(\.profile) + report.waiting.compactMap(\.profile))
        func tags(tool: AgentKind, profile: String?) -> String {
            var text = ""
            if tools.count > 1 { text += " · " + t.agentKindBadge(tool) }
            if profiles.count > 1, let profile { text += " · " + profile }
            return text
        }
        for session in report.sessions {
            var label = clip(session.name) + tags(tool: session.tool, profile: session.profile)
            if session.source == .process { label += " · " + t.processOnlyNote }
            if session.suspended { label += " · \(PopoverState.SessionRow.suspendedLabel)" }
            if let shells = PopoverState.SessionRow.backgroundShellsLabel(session.activeShells) { label += " · " + shells }
            if let idle = PopoverState.SessionRow.idleShellsLabel(session.idleShells) { label += " · " + idle }
            working.append(Row(label: label, elapsed: elapsed(session.elapsedSeconds)))
            let truncated = session.children.count > Tunables.maxChildrenBeforeTruncation
            let shown = truncated ? Array(session.children.prefix(Tunables.childrenShownWhenTruncated)) : session.children
            for child in shown {
                var name = clip(child.name)
                if let phase = child.phase, !phase.isEmpty { name += " · \(phase)" }
                working.append(Row(label: "  ↳ " + name, elapsed: elapsed(child.elapsedSeconds)))
            }
            if shown.count < session.children.count {
                working.append(Row(label: "  ↳ " + t.moreChildren(session.children.count - shown.count), elapsed: ""))
            }
        }
        let waiting = report.waiting.map {
            Row(label: clip($0.name) + tags(tool: $0.tool, profile: $0.profile), elapsed: elapsed($0.elapsedSeconds), detail: PopoverState.WaitingRow.detail)
        }
        guard !working.isEmpty || !waiting.isEmpty else { return [] }

        let width = (working + waiting).map { $0.label.count }.max() ?? 0
        let elapsedWidth = (working + waiting).map { $0.elapsed.count }.max() ?? 0
        func render(_ row: Row) -> String {
            var line = "  " + row.label.padding(toLength: width, withPad: " ", startingAt: 0)
            line += "  " + String(repeating: " ", count: max(0, elapsedWidth - row.elapsed.count)) + row.elapsed
            if let detail = row.detail { line += "  " + detail }
            return line.trimmingTrailingSpaces()
        }

        var lines: [String] = []
        if !working.isEmpty { lines += ["", t.agentsSection] + working.map(render) }
        if !waiting.isEmpty { lines += ["", t.waitingSection] + waiting.map(render) }
        return lines
    }

    private static func elapsed(_ seconds: Int) -> String {
        ElapsedFormatter.string(seconds: TimeInterval(seconds))
    }

    // MARK: Switch confirmations

    static func lidAwakeConfirmation(_ report: StatusReport) -> String {
        guard let lid = report.lidAwake else { return t.unknownState(t.lidAwakeSwitchTitle) + "\n" }
        var line = t.colon(t.lidAwakeSwitchTitle) + lid.detail
        if lid.enabled { line += " (\(t.lidScope(lid.scope)))" }
        return line + simulationSuffix(report) + "\n"
    }

    static func idleSleepConfirmation(_ report: StatusReport) -> String {
        guard let idle = report.idleSleep else { return t.unknownState(t.idleSleepSettingName) + "\n" }
        return t.colon(t.idleSleepSettingName) + "\(idle.setting ? t.settingOn : t.settingOff) · \(idleSleepLine(idle))"
            + simulationSuffix(report) + "\n"
    }

    static func shutdownConfirmation(_ report: StatusReport) -> String {
        guard let shutdown = report.shutdown else { return t.unknownState(t.shutdownSwitchTitle) + "\n" }
        // Titled with what will happen: a shutdown that falls back to a sleep reads as a sleep.
        let title = t.endActionSwitchTitle(shutdown.wordedAction)
        var text = t.colon(title) + shutdown.detail + simulationSuffix(report) + "\n"
        if shutdown.state != "disarmed" { text += t.endActionArmedReminder(shutdown.wordedAction) + "\n" }
        return text
    }

    /// "Keep awake: on, 1 h 59 left" after `hold` and `hold off`.
    static func manualHoldConfirmation(_ report: StatusReport) -> String {
        guard let hold = report.manualHold else { return t.unknownState(t.rowManualHold) + "\n" }
        return t.colon(t.rowManualHold) + hold.detail + simulationSuffix(report) + "\n"
    }

    // MARK: Settings

    /// `config list`: the settings by window section, each with its name (what `config set` takes),
    /// its value and its label.
    static func configList(_ report: ConfigReport) -> String {
        var lines = [t.configListTitle(running: report.app == .running)]
        let rows = ConfigKey.allCases.map { key in (key, valueText(key, report)) }
        let keyWidth = rows.map { $0.0.rawValue.count }.max() ?? 0
        let valueWidth = rows.map { $0.1.count }.max() ?? 0
        for section in ConfigSection.allCases {
            lines += ["", section.title]
            for key in section.keys {
                let value = valueText(key, report)
                lines.append(
                    ("  " + key.rawValue.padding(toLength: keyWidth, withPad: " ", startingAt: 0) + "  "
                        + value.padding(toLength: valueWidth, withPad: " ", startingAt: 0) + "  " + key.title)
                        .trimmingTrailingSpaces())
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func valueText(_ key: ConfigKey, _ report: ConfigReport) -> String {
        t.configValueText(key, report.value(key) ?? key.defaultValue)
    }

    /// `config get` and `config set`: "grace: 2 min".
    static func configEntry(_ key: ConfigKey, _ value: ConfigValue, simulated: Bool = false) -> String {
        t.colon(key.rawValue) + t.configValueText(key, value) + (simulated ? t.dryRunSuffix : "") + "\n"
    }

    /// "already armed (grace 2 min), --grace 10 ignored" when the reply's grace is not the one
    /// asked for (arming an armed Mac keeps its grace); nil otherwise.
    static func graceIgnoredNote(requested: TimeInterval, report: StatusReport) -> String? {
        guard let kept = report.shutdown?.graceSeconds, kept != Int(requested.rounded()) else { return nil }
        return t.graceIgnored(kept: ElapsedFormatter.duration(seconds: TimeInterval(kept)), requested: Int(requested.rounded()))
    }

    private static func simulationSuffix(_ report: StatusReport) -> String {
        report.dryRun == true ? t.dryRunSuffix : ""
    }

    // MARK: Doctor

    static func doctor(_ report: DoctorReport) -> String {
        var rows: [(String, String)] = [
            (t.rowSudoersRule, t.privilegeStatus(report.privilegeRule)),
            (t.rowAppleEvent, t.appleEventStatus(report.appleEventPermission)),
            (t.rowLoginItem, t.loginItemStatus(report.loginItem)),
            (t.rowSleepBlockedByUs, report.ownsSleepDisabled ? t.yes : t.no),
            (t.rowBootReset, t.bootReset(installed: report.bootResetInstalled)),
            (t.rowDryRun, report.dryRun ? t.yes : t.no),
            (t.rowAppVersion, report.appVersion),
            (t.rowCLIVersion, report.cliVersion),
            ("macOS", report.macOSVersion),
            ("Claude Code", report.claudeVersion ?? t.noSession),
        ]
        if !report.claudeRoots.isEmpty { rows.append((t.rowClaudeRoots, report.claudeRoots.joined(separator: ", "))) }
        if let authorization = report.notificationAuthorization {
            rows.append((t.rowNotifications, t.notificationAuthorizationStatus(authorization)))
        }
        // Only when macOS lets us read it without privilege.
        if let immediately = report.passwordRequiredImmediately {
            rows.append((t.rowPasswordAfterSleep, t.passwordAfterSleep(immediately)))
        }
        if report.appVersion != report.cliVersion {
            rows.append((t.rowWarning, t.versionsDiffer))
        }
        var lines = [t.doctorTitle, ""] + aligned(rows)
        if !report.notes.isEmpty { lines += [""] + report.notes.map { "  - " + $0 } }
        return lines.joined(separator: "\n") + "\n"
    }

    static func offlineDoctor(cliVersion: String, macOSVersion: String) -> String {
        let rows: [(String, String)] = [
            (t.rowApp, t.appNotRunning),
            (t.rowCLIVersion, cliVersion),
            ("macOS", macOSVersion),
        ]
        let lines = [t.doctorOfflineTitle, ""] + aligned(rows) + ["", t.startAppForMore]
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Helpers

    /// "  Label   value" lines with the values in one column.
    private static func aligned(_ rows: [(String, String)]) -> [String] {
        let width = rows.map { $0.0.count }.max() ?? 0
        return rows.map { "  " + $0.0.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + $0.1 }
    }

    private static func clip(_ name: String, limit: Int = 48) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)) + "…"
    }
}

extension String {
    fileprivate func trimmingTrailingSpaces() -> String {
        var copy = self
        while copy.last == " " { copy.removeLast() }
        return copy
    }
}
