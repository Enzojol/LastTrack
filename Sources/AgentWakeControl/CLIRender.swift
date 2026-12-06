import AgentWakeCore
import Foundation

/// Human (French) output of the CLI. Pure: takes reports, returns text.
enum CLIRender {
    static let help = """
        agentwake : voir les agents Claude Code au travail et piloter AgentWake.

        USAGE
          agentwake status [--json]        état de l’app, interrupteurs, énergie, agents au travail
          agentwake agents [--json]        seulement les agents au travail (et les sessions en attente)
          agentwake awake on|off [--always]
                                           rester éveillé capot fermé ; --always : même sans agent
                                           (off remet la portée à « pendant le travail »)
          agentwake awake idle on|off      empêcher la veille automatique pendant le travail des
                                           agents (activé par défaut, sans autorisation)
          agentwake shutdown arm [--grace <secondes>]
                                           éteindre le Mac quand le dernier agent a fini
          agentwake shutdown disarm        désarmer l’extinction
          agentwake shutdown cancel        annuler un compte à rebours en cours (et désarmer)
          agentwake wait [--timeout <secondes>]
                                           attendre qu’il n’y ait plus de travail (sortie 0)
          agentwake doctor [--json]        autorisation sudoers, événement Apple, démarrage, versions
          agentwake --version
          agentwake --help

        OPTIONS
          --json     une seule ligne JSON stable sur la sortie standard (status, agents,
                     interrupteurs, doctor). Les interrupteurs répondent avec le même JSON que status.
          --grace    délai sans agent avant le compte à rebours de 60 s (0 à 3600, 120 par défaut).
          --timeout  abandonne l’attente après ce nombre de secondes (sortie 1).
          --dry-run  parle à une instance lancée avec AgentWakeApp --dry-run (son propre socket),
                     jamais à l’app installée ; sans instance dry-run, sortie 1. Aussi
                     AGENTWAKE_DRY_RUN=1. En dry run, AGENTWAKE_SUPPORT_DIR désigne le dossier
                     de cette instance.

        SANS L’APP
          status, agents et wait fonctionnent seuls : ils lisent l’état de Claude Code eux-mêmes
          et affichent « app non lancée ». Les interrupteurs ont besoin de l’app, lancée si elle
          est installée dans ~/Applications. doctor sans l’app n’affiche que ce que le CLI sait.

        ATTENTION
          shutdown arm éteint vraiment le Mac après le dernier agent. À n’armer que sur demande.
          wait compte aussi la session qui l’appelle : lancé depuis un agent, il n’en sort pas
          tant que cet agent travaille.

        CODES DE SORTIE
          0  ok
          1  app injoignable (interrupteurs, doctor), ou délai dépassé pour wait
          2  usage incorrect
          3  refusé (par exemple autorisation manquante)
          4  interrupteur : délai dépassé, la requête a peut-être été appliquée (l’état lu
             ensuite est affiché, ou « état inconnu »)

        """

    static let shortUsage = """
        usage : agentwake status [--json] | agents [--json] | awake on|off [--always]
                          | awake idle on|off
                          | shutdown arm [--grace <s>] | disarm | cancel
                          | wait [--timeout <s>] | doctor [--json] | --version | --help
                          [--dry-run]

        """

    // MARK: Status

    static func status(_ report: StatusReport) -> String {
        var lines: [String] = []
        let running = report.app == .running
        var title = running ? "AgentWake · app en marche" : "AgentWake · app non lancée (analyse locale, interrupteurs indisponibles)"
        if report.dryRun == true { title += " · \(Wording.dryRunBadge.lowercased())" }
        lines.append(title)
        lines.append("")

        var rows: [(String, String)] = [("Travail", workLine(report))]
        if let health = scanHealth(report.work) { rows.append(("Attention", health)) }
        if let shutdown = report.shutdown {
            let cancel = shutdown.pendingFallback == nil ? "" : " · pour l’empêcher : agentwake shutdown cancel"
            rows.append(("Extinction", shutdown.detail + cancel))
        }
        if let lid = report.lidAwake {
            rows.append(("Capot fermé", lid.enabled ? "\(lid.detail) · \(scopeLabel(lid.scope))" : lid.detail))
            if let problem = lid.problem { rows.append(("Attention", problem)) }
        }
        if let idle = report.idleSleep { rows.append(("Veille auto", idleSleepLine(idle))) }
        if let power = report.power { rows.append(("Énergie", power.frenchSummary)) }
        lines += aligned(rows)

        lines += agentLines(report)
        return lines.joined(separator: "\n") + "\n"
    }

    static func agents(_ report: StatusReport) -> String {
        let body = agentLines(report)
        if body.isEmpty { return "Personne au travail.\n" }
        // The lists start with a blank separator line; an agents-only view does not need it.
        return body.dropFirst().joined(separator: "\n") + "\n"
    }

    private static func workLine(_ report: StatusReport) -> String {
        let count = report.work.agentCount
        if count == 0, report.work.present, let left = report.work.waitingHoldSeconds, report.work.waitingCount > 0 {
            return WaitingHold.headline(waitingSessions: report.work.waitingCount, secondsLeft: left)
        }
        var line = switch count {
        case 0: "Personne au travail"
        default: "\(count) \(Wording.plural(count, "agent")) au travail"
        }
        if count > 0 {
            let sessions = report.work.sessionCount
            line += " · \(sessions) session\(sessions > 1 ? "s" : "")"
        }
        return line
    }

    static let unrecognizedFormat = "format de session non reconnu"
    static let scanFailed = "lecture des sessions impossible"

    /// Why the shutdown may be held off although nobody is listed, nil when the scan is clean.
    static func scanHealth(_ work: StatusReport.Work) -> String? {
        var parts: [String] = []
        if work.scanFailed { parts.append(scanFailed) }
        if work.uncertainCount > 0 {
            parts.append("\(work.uncertainCount) session\(work.uncertainCount > 1 ? "s" : "") à l’état inconnu (\(unrecognizedFormat) ?)")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ") + " : l’extinction attend"
    }

    /// The French line for the idle-sleep state of a report.
    static func idleSleepLine(_ idle: StatusReport.IdleSleep) -> String {
        idle.prevented ? IdleAwakeState.preventedLine : idle.detail
    }

    private static func scopeLabel(_ scope: LidAwakeScope) -> String {
        switch scope {
        case .agents: "pendant le travail des agents"
        case .always: "en permanence"
        }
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
        for session in report.sessions {
            var label = clip(session.name)
            if session.suspended { label += " · \(PopoverState.SessionRow.suspendedLabel)" }
            if session.activeShells > 0 {
                label += " · \(session.activeShells) commande\(session.activeShells > 1 ? "s" : "") en arrière-plan"
            }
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
                working.append(Row(label: "  ↳ + \(session.children.count - shown.count) autres", elapsed: ""))
            }
        }
        let waiting = report.waiting.map {
            Row(label: clip($0.name), elapsed: elapsed($0.elapsedSeconds), detail: PopoverState.WaitingRow.detail)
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
        if !working.isEmpty { lines += ["", Wording.agentsSection] + working.map(render) }
        if !waiting.isEmpty { lines += ["", Wording.waitingSection] + waiting.map(render) }
        return lines
    }

    private static func elapsed(_ seconds: Int) -> String {
        ElapsedFormatter.string(seconds: TimeInterval(seconds))
    }

    // MARK: Switch confirmations

    static func lidAwakeConfirmation(_ report: StatusReport) -> String {
        guard let lid = report.lidAwake else { return "\(Wording.lidAwakeSwitchTitle) : état inconnu.\n" }
        var line = "\(Wording.lidAwakeSwitchTitle) : \(lid.detail)"
        if lid.enabled { line += " (\(scopeLabel(lid.scope)))" }
        return line + simulationSuffix(report) + "\n"
    }

    static func idleSleepConfirmation(_ report: StatusReport) -> String {
        guard let idle = report.idleSleep else { return "\(Wording.keepAwakeWhileWorking) : état inconnu.\n" }
        return "\(Wording.keepAwakeWhileWorking) : \(idle.setting ? "activé" : "désactivé") · \(idleSleepLine(idle))"
            + simulationSuffix(report) + "\n"
    }

    static func shutdownConfirmation(_ report: StatusReport) -> String {
        guard let shutdown = report.shutdown else { return "\(Wording.shutdownSwitchTitle) : état inconnu.\n" }
        var text = "\(Wording.shutdownSwitchTitle) : \(shutdown.detail)\(simulationSuffix(report))\n"
        if shutdown.state != "disarmed" {
            text += "Le Mac s’éteindra après le dernier agent. Pour annuler : agentwake shutdown disarm\n"
        }
        return text
    }

    /// "déjà armé (délai 2 min), --grace 10 ignoré" when the reply's grace is not the one asked
    /// for (arming an armed Mac keeps its grace); nil otherwise.
    static func graceIgnoredNote(requested: TimeInterval, report: StatusReport) -> String? {
        guard let kept = report.shutdown?.graceSeconds, kept != Int(requested.rounded()) else { return nil }
        return "déjà armé (délai \(ElapsedFormatter.duration(seconds: TimeInterval(kept)))), --grace \(Int(requested.rounded())) ignoré"
    }

    private static func simulationSuffix(_ report: StatusReport) -> String {
        report.dryRun == true ? " (simulation)" : ""
    }

    // MARK: Doctor

    static func doctor(_ report: DoctorReport) -> String {
        var rows: [(String, String)] = [
            ("Règle sudoers", privilege(report.privilegeRule)),
            ("Événement Apple", appleEvent(report.appleEventPermission)),
            ("Lancer au démarrage", loginItem(report.loginItem)),
            ("Veille bloquée par nous", report.ownsSleepDisabled ? "oui" : "non"),
            ("Remise à zéro au boot", report.bootResetInstalled ? "installée" : "absente"),
            ("Simulation", report.dryRun ? "oui" : "non"),
            ("Version de l’app", report.appVersion),
            ("Version du CLI", report.cliVersion),
            ("macOS", report.macOSVersion),
            ("Claude Code", report.claudeVersion ?? "aucune session"),
        ]
        if report.appVersion != report.cliVersion {
            rows.append(("Attention", "versions différentes entre l’app et le CLI"))
        }
        var lines = ["AgentWake · diagnostic", ""] + aligned(rows)
        if !report.notes.isEmpty { lines += [""] + report.notes.map { "  - " + $0 } }
        return lines.joined(separator: "\n") + "\n"
    }

    static func offlineDoctor(cliVersion: String, macOSVersion: String) -> String {
        let rows: [(String, String)] = [
            ("App", "non lancée"),
            ("Version du CLI", cliVersion),
            ("macOS", macOSVersion),
        ]
        let lines = ["AgentWake · diagnostic (app injoignable)", ""] + aligned(rows)
            + ["", "Lance l’app pour voir la règle sudoers, l’événement Apple et le démarrage."]
        return lines.joined(separator: "\n") + "\n"
    }

    private static func privilege(_ value: PrivilegeStatus) -> String {
        switch value {
        case .installed: "installée"
        case .missing: "absente"
        case .unknown: "inconnue"
        }
    }

    private static func appleEvent(_ value: AppleEventPermission) -> String {
        switch value {
        case .granted: "accordé"
        case .denied: "refusé : veille à la place (extinction forcée avec la règle sudoers)"
        case .wouldPrompt: "pas encore accordé : demandé quand vous armez l’extinction"
        case .unknown: "inconnu"
        }
    }

    private static func loginItem(_ value: LoginItemStatus) -> String {
        switch value {
        case .enabled: "activé"
        case .disabled: "désactivé"
        case .unknown: "inconnu"
        }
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
