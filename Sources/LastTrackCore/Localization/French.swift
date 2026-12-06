import Foundation

private let app = LastTrackVersion.appName
private let cli = LastTrackVersion.cliName

/// French typography: a no-break space before `:` `;` `?` `!` and `%`, and inside « ». The French
/// table writes ordinary spaces so the text stays readable, and wraps such strings in `fr(_:)`.
/// Apostrophes are typographic (’) and written as such.
public enum FrenchTypography {
    public static let noBreakSpace = "\u{00A0}"

    public static func apply(_ text: String) -> String {
        var result = text
        for mark in [":", ";", "?", "!", "%", "»"] {
            result = result.replacingOccurrences(of: " " + mark, with: noBreakSpace + mark)
        }
        return result.replacingOccurrences(of: "« ", with: "«" + noBreakSpace)
    }
}

private func fr(_ text: String) -> String { FrenchTypography.apply(text) }

/// French, complete. Vouvoiement, Mac vocabulary ("cliquez", "Réglages Système").
public struct French: Localization {
    public init() {}

    /// French plural: singular for 0 and 1.
    private func plural(_ count: Int, _ one: String, _ other: String) -> String {
        abs(count) <= 1 ? one : other
    }

    // MARK: Shared

    public func colon(_ head: String) -> String { fr("\(head) : ") }
    public let settingOn = "activé"
    public let settingOff = "désactivé"
    public let yes = "oui"
    public let no = "non"

    // MARK: Popover

    public let shutdownSwitchTitle = "Éteindre le Mac quand tout est fini"
    public let lidAwakeSwitchTitle = "Rester éveillé capot fermé"
    public let keepAwakeMenuItem = "Empêcher la veille pendant le travail"
    public let launchAtLoginMenuItem = "Lancer au démarrage"
    public let quitMenuItem = "Quitter"
    public let cancel = "Annuler"
    public let agentsSection = "AU TRAVAIL"
    public let waitingSection = "EN ATTENTE"
    public let switchesSection = "INTERRUPTEURS"
    public let dryRunBadge = "SIMULATION"

    public func sectionAccessibility(_ title: String, dryRun: Bool) -> String {
        dryRun ? "\(title.lowercased()), mode simulation" : title.lowercased()
    }

    public let menuAccessibility = "Menu \(app)"
    public let nobodyAtWork = "Personne au travail"
    public let standbyCanSleep = "Le Mac peut se mettre en veille."
    public let standbyInvite = "Lancez une session Claude Code et elle passera ici."

    public func agentsAtWork(_ count: Int) -> String {
        "\(count) \(plural(count, "agent", "agents")) au travail"
    }

    public func waitingHoldHeadline(sessions: Int, remaining: String) -> String {
        "Personne au travail · \(sessions) \(plural(sessions, "session", "sessions")) en attente (encore \(remaining))"
    }

    public let waitingForYou = "attend une réponse"

    public func moreChildren(_ count: Int) -> String { "+ \(count) \(plural(count, "autre", "autres"))" }

    public func moreChildrenAccessibility(_ count: Int) -> String {
        "et \(count) \(plural(count, "autre agent", "autres agents"))"
    }

    public let suspended = "suspendue"

    public func backgroundCommands(_ count: Int) -> String {
        "\(count) \(plural(count, "commande", "commandes")) en arrière-plan"
    }

    public func idleCommands(_ count: Int) -> String {
        count <= 1
            ? "\(count) commande inactive (ignorée pour la veille)"
            : "\(count) commandes inactives (ignorées pour la veille)"
    }

    public func workingFor(_ elapsed: String) -> String { "au travail depuis \(elapsed)" }
    public func idleFor(_ elapsed: String) -> String { "inactive depuis \(elapsed)" }
    public func childAccessibility(name: String, elapsed: String) -> String { "\(name), depuis \(elapsed)" }
    public func waitingAccessibility(name: String, elapsed: String) -> String { "\(name), attend une réponse depuis \(elapsed)" }

    public func powerSummary(onBattery: Bool, percent: Int?, unreadable: Bool, thermal: ThermalLevel) -> String {
        var parts = [onBattery ? "Batterie" : "Secteur"]
        if let percent {
            parts.append(fr("\(percent) %"))
        } else if unreadable {
            parts.append("charge illisible")
        }
        let temperature = switch thermal {
        case .nominal: "normale"
        case .fair: "tiède"
        case .serious: "élevée"
        case .critical: "critique"
        }
        parts.append("température \(temperature)")
        return parts.joined(separator: " · ")
    }

    public func powerAccessibility(_ summary: String) -> String { fr("Alimentation : \(summary)") }

    public func barAccessibility(symbol: BarSymbol, count: Int?) -> String {
        let meaning = switch symbol {
        case .idle: "personne au travail"
        case .working: "agents au travail"
        case .shutdownArmed: "extinction armée"
        case .heldAwake: "reste éveillé capot fermé"
        }
        guard let count else { return "\(app), \(meaning)" }
        return "\(app), \(count) \(plural(count, "agent", "agents")), \(meaning)"
    }

    public let permissionPromptHelp = "Ouvre la demande d’autorisation administrateur"
    public let resetSleepHelp = "Ouvre la demande administrateur qui remet SleepDisabled à 0"
    public let permissionNeededAccessibility = "Autorisation requise"
    public let cancelSleepAccessibility = "Annuler la mise en veille"
    public let controlSocketUnavailable =
        fr("Commande \(cli) indisponible : le socket de contrôle n’a pas pu être ouvert. Relancez \(app).")

    // MARK: Lid-closed switch

    public func lidAwakeDetail(_ state: LidAwakeState) -> String {
        switch state {
        case .off: "inactif"
        case .needsPermission: "autorisation requise"
        case .ready: "prêt, aucun agent"
        case .holding: "actif"
        case .releasedBattery(let percent?): fr("coupé : batterie \(percent) %")
        case .releasedBattery(nil): fr("coupé : batterie illisible")
        case .releasedThermal: fr("coupé : température")
        }
    }

    public let lidAwakeAlwaysSuffix = "en permanence"

    public func lidScope(_ scope: LidAwakeScope) -> String {
        switch scope {
        case .agents: "pendant le travail des agents"
        case .always: "en permanence"
        }
    }

    public let stuckLine = "Le Mac ne peut pas se mettre en veille (SleepDisabled=1)"
    public let stuckResetAction = "Remettre la veille"
    public let stuckReinstallAction = "réinstaller l’autorisation"
    public var stuckDoctorNote: String {
        fr("\(stuckLine) : \(app) l’a mis à 1, mais la règle sudoers ne répond plus pour le remettre à 0. Ouvrez \(app) et cliquez sur « \(stuckResetAction) ».")
    }

    public func sleepDisabledProblem(_ problem: SleepDisabledProblem) -> String {
        switch problem {
        case .stuck: stuckLine
        case .releaseDidNotTake(let retryIn): fr("SleepDisabled reste à 1 après la remise à 0 : nouvel essai dans \(retryIn) s")
        case .commandFailed(let retryIn): fr("la commande pmset a échoué : nouvel essai dans \(retryIn) s")
        }
    }

    // MARK: Idle sleep

    public func idleSleepDetail(_ state: IdleAwakeState) -> String {
        switch state {
        case .off: fr("réglage coupé : la veille automatique reste possible pendant le travail")
        case .ready: fr("veille automatique possible : aucun agent")
        case .holding: fr("veille automatique empêchée : agents au travail")
        case .releasedBattery(let percent?): fr("veille automatique possible : batterie \(percent) %")
        case .releasedBattery(nil): fr("veille automatique possible : batterie illisible")
        case .releasedThermal: fr("veille automatique possible : température")
        }
    }

    public let idleSleepSettingName = "Empêcher la veille pendant le travail"

    // MARK: Shutdown switch

    public func shutdownDetail(_ display: ShutdownDisplay) -> String {
        switch display {
        case .disarmed: "désarmé"
        case .waitingForAgent: "armé, attend un agent"
        case .armed(let grace): "armé, extinction \(ElapsedFormatter.duration(seconds: grace)) après le dernier agent"
        case .countdown(let secondsLeft): "extinction dans \(secondsLeft) s"
        }
    }

    public func waitingHoldShutdownDetail(remaining: String, grace: String) -> String {
        "armé, attend la fin de l’attente (encore \(remaining)), puis extinction après \(grace)"
    }

    public func pendingSleepDetail(secondsLeft: Int, resetFailed: Bool) -> String {
        "veille dans \(secondsLeft) s si le Mac est encore allumé" + (resetFailed ? " (SleepDisabled n’a pas pu être remis à 0)" : "")
    }

    public let consentRequested = fr("autorisation d’automatisation demandée : répondez à la fenêtre")
    public let consentDenied =
        fr("autorisation d’automatisation refusée : veille à la place (extinction forcée si la règle sudoers est installée). Réglages Système > Confidentialité et sécurité > Automatisation")
    public let consentNotYetAskedNote =
        fr("Autorisation d’automatisation pas encore accordée : elle sera demandée quand vous armerez l’extinction. Sans elle, veille à la place (extinction forcée si la règle sudoers est installée).")
    public let consentDeniedNote =
        fr("Autorisation d’automatisation refusée : l’extinction mettra le Mac en veille à la place (extinction forcée si la règle sudoers est installée). Pour l’accorder : Réglages Système > Confidentialité et sécurité > Automatisation.")

    // MARK: Countdown panel

    public func countdownTitle(pending: Bool) -> String { pending ? "MISE EN VEILLE DU MAC" : "EXTINCTION DU MAC" }

    public func countdownSpoken(secondsLeft: Int, pending: Bool) -> String {
        "\(pending ? "Veille" : "Extinction") dans \(secondsLeft) \(plural(secondsLeft, "seconde", "secondes"))"
    }

    public func countdownSubtitle(pending: Bool, dryRun: Bool) -> String {
        if pending { return "Si le Mac est encore allumé (une app a refusé de quitter)." }
        return dryRun ? fr("Tous les agents ont fini. Simulation : rien ne sera éteint.") : "Tous les agents ont fini."
    }

    public func countdownCancelAccessibility(pending: Bool) -> String {
        pending ? "Annuler la mise en veille" : "Annuler l’extinction"
    }

    // MARK: CLI help

    public let helpSummary = "voir les agents Claude Code au travail et piloter \(app)."
    public let helpUsageTitle = "USAGE"
    public let helpCommands = [
        HelpEntry("status [--json]", ["état de l’app, interrupteurs, énergie, agents au travail"]),
        HelpEntry("agents [--json]", ["seulement les agents au travail (et les sessions en attente)"]),
        HelpEntry("awake on|off [--always]", [
            fr("rester éveillé capot fermé ; --always : même sans agent"),
            fr("(off remet la portée à « pendant le travail »)"),
        ]),
        HelpEntry("awake idle on|off", [
            "empêcher la veille automatique pendant le travail des",
            "agents (activé par défaut, sans autorisation)",
        ]),
        HelpEntry("shutdown arm [--grace <secondes>]", ["éteindre le Mac quand le dernier agent a fini"]),
        HelpEntry("shutdown disarm", ["désarmer l’extinction"]),
        HelpEntry("shutdown cancel", ["annuler un compte à rebours en cours (et désarmer)"]),
        HelpEntry("wait [--timeout <secondes>]", ["attendre qu’il n’y ait plus de travail (sortie 0)"]),
        HelpEntry("doctor [--json]", ["règle sudoers, événement Apple, démarrage, versions"]),
        HelpEntry("--version"),
        HelpEntry("--help"),
    ]
    public let helpOptionsTitle = "OPTIONS"
    public let helpOptions = [
        HelpEntry("--json", [
            "une seule ligne JSON stable sur la sortie standard (status, agents, interrupteurs,",
            "doctor). Les interrupteurs répondent avec le même JSON que status. Clés, codes et",
            "textes ne changent pas avec la langue.",
        ]),
        HelpEntry("--grace", ["délai sans agent avant le compte à rebours de 60 s (0 à 3600, 120 par défaut)."]),
        HelpEntry("--timeout", ["abandonne l’attente après ce nombre de secondes (sortie 1)."]),
        HelpEntry("--dry-run", [
            "parle à une instance lancée avec \(LastTrackVersion.appExecutableName) --dry-run (son propre socket),",
            "jamais à l’app installée ; sans instance dry-run, sortie 1. Aussi \(DryRun.environmentKey)=1.",
            "En dry run, \(LastTrackPaths.supportDirectoryOverrideKey) désigne le dossier de cette instance.",
        ].map(fr)),
    ]
    public let helpSections = [
        HelpSection("SANS L’APP", [
            "status, agents et wait fonctionnent seuls : ils lisent l’état de Claude Code eux-mêmes",
            "et affichent « app non lancée ». Les interrupteurs ont besoin de l’app, lancée si elle",
            "est installée dans ~/Applications. doctor sans l’app n’affiche que ce que le CLI sait.",
        ].map(fr)),
        HelpSection("LANGUE", [
            "La première de vos langues préférées que parle \(app) (anglais, français), sinon l’anglais.",
            "Pour choisir : \(Language.environmentKey)=en|fr pour une commande, ou pour l’app et le CLI à la fois :",
            "defaults write \(LastTrackVersion.bundleIdentifier) \(Language.defaultsKey) en   (defaults delete pour revenir)",
        ].map(fr)),
        HelpSection("ATTENTION", [
            "shutdown arm éteint vraiment le Mac après le dernier agent. À n’armer que sur demande.",
            "wait compte aussi la session qui l’appelle : lancé depuis un agent, il n’en sort pas",
            "tant que cet agent travaille.",
        ].map(fr)),
        HelpSection("CODES DE SORTIE", [
            "0  ok",
            "1  app injoignable (interrupteurs, doctor), ou délai dépassé pour wait",
            "2  usage incorrect",
            "3  refusé (par exemple autorisation manquante)",
            "4  interrupteur : délai dépassé, la requête a peut-être été appliquée (l’état lu",
            "   ensuite est affiché, ou « état inconnu »)",
        ].map(fr)),
    ]
    public let shortUsageLead = fr("usage :")

    // MARK: CLI status

    public func statusTitle(running: Bool) -> String {
        running ? "\(app) · app en marche" : "\(app) · app non lancée (analyse locale, interrupteurs indisponibles)"
    }

    public let rowWork = "Travail"
    public let rowWarning = "Attention"
    public let rowShutdown = "Extinction"
    public let rowLidClosed = "Capot fermé"
    public let rowIdleSleep = "Veille auto"
    public let rowPower = "Énergie"
    public let pendingFallbackHint = fr("pour l’empêcher : \(cli) shutdown cancel")
    public let nobodyAtWorkSentence = "Personne au travail."

    public func sessionCount(_ count: Int) -> String { "\(count) \(plural(count, "session", "sessions"))" }

    public let scanFailed = "lecture des sessions impossible"

    public func uncertainSessions(_ count: Int) -> String {
        fr("\(count) \(plural(count, "session", "sessions")) à l’état inconnu (format de session non reconnu ?)")
    }

    public func shutdownHeldOff(_ reasons: String) -> String { fr("\(reasons) : l’extinction attend") }
    public func unknownState(_ title: String) -> String { fr("\(title) : état inconnu.") }

    public let shutdownArmedReminder = fr("Le Mac s’éteindra après le dernier agent. Pour annuler : \(cli) shutdown disarm")

    public func graceIgnored(kept: String, requested: Int) -> String {
        "déjà armé (délai \(kept)), --grace \(requested) ignoré"
    }

    public let dryRunSuffix = " (simulation)"

    // MARK: CLI doctor

    public let doctorTitle = "\(app) · diagnostic"
    public let doctorOfflineTitle = "\(app) · diagnostic (app injoignable)"
    public let rowSudoersRule = "Règle sudoers"
    public let rowAppleEvent = "Événement Apple"
    public let rowLoginItem = "Lancer au démarrage"
    public let rowSleepBlockedByUs = "Veille bloquée par nous"
    public let rowBootReset = "Remise à zéro au démarrage"
    public let rowDryRun = "Simulation"
    public let rowAppVersion = "Version de l’app"
    public let rowCLIVersion = "Version du CLI"
    public let rowApp = "App"
    public let noSession = "aucune session"
    public let versionsDiffer = "versions différentes entre l’app et le CLI"
    public let appNotRunning = "non lancée"
    public let startAppForMore = "Lancez l’app pour voir la règle sudoers, l’événement Apple et le démarrage."

    public func privilegeStatus(_ status: PrivilegeStatus) -> String {
        switch status {
        case .installed: "installée"
        case .missing: "absente"
        case .unknown: "inconnue"
        }
    }

    public func bootReset(installed: Bool) -> String { installed ? "installée" : "absente" }

    public func appleEventStatus(_ permission: AppleEventPermission) -> String {
        switch permission {
        case .granted: "accordé"
        case .denied: fr("refusé : veille à la place (extinction forcée avec la règle sudoers)")
        case .wouldPrompt: fr("pas encore accordé : demandé quand vous armez l’extinction")
        case .unknown: "inconnu"
        }
    }

    public func loginItemStatus(_ status: LoginItemStatus) -> String {
        switch status {
        case .enabled: "activé"
        case .disabled: "désactivé"
        case .unknown: "inconnu"
        }
    }

    // MARK: CLI errors

    public func usageProblem(_ problem: UsageProblem) -> String {
        let text = switch problem {
        case .noCommand: "Aucune commande."
        case .alwaysWithIdle: "--always ne s’utilise pas avec « awake idle »."
        case .idleExpectsOnOff(nil): "« awake idle » attend on ou off."
        case .idleExpectsOnOff(let got?): "« awake idle » attend on ou off, pas « \(got) »."
        case .extraArguments(let command, let extra): "Arguments en trop pour « \(command) » : \(extra)."
        case .alwaysOnlyWithOn: "--always ne s’utilise qu’avec « awake on »."
        case .awakeExpectsOnOff(let got): "« awake » attend on ou off, pas « \(got) »."
        case .graceOnlyWithArm: "--grace ne s’utilise qu’avec « shutdown arm »."
        case .shutdownExpectsAction(let got): "« shutdown » attend arm, disarm ou cancel, pas « \(got) »."
        case .unknownCommand(let name): "Commande inconnue : \(name)."
        case .graceRange(let min, let max): "--grace attend un nombre de secondes entre \(min) et \(max)."
        case .timeoutNotPositive: "--timeout attend un nombre de secondes positif."
        case .missingValue(let option): "\(option) attend une valeur."
        case .unknownOption(let command, let option): "Option inconnue pour « \(command) » : \(option)."
        case .missingArgument(let command): "« \(command) » attend un argument de plus."
        }
        return fr(text)
    }

    public let dryRunFlagMismatch = "--dry-run demandé mais le CLI vise l’app réelle, rien n’est envoyé."
    public let unexpectedReplyScanningLocally = "réponse inattendue de l’app, analyse locale à la place."
    public let badReplyScanningLocally = "l’app ne répond pas correctement, analyse locale à la place."
    public let waitDone = "Plus personne au travail."
    public let waitTimedOut = "délai dépassé, du travail est encore en cours."
    public let answeredByDryRun =
        fr("attention, l’instance qui a répondu est une simulation (dry-run) : rien n’a changé pour de vrai.")

    public func warning(_ text: String) -> String { fr("Attention : ") + text }

    public let timedOutCurrentState = fr("délai dépassé, la requête a peut-être été appliquée. État actuel :")
    public let timedOutUnknownState = "délai dépassé, état inconnu, la requête a peut-être été appliquée."
    public let noDryRunInstance = "aucune instance dry-run lancée (\(LastTrackVersion.appExecutableName) --dry-run)."
    public let appNotInstalled = "l’app n’est pas lancée et n’est pas installée dans ~/Applications."
    public let appLaunchedNoAnswer = "l’app a été lancée mais ne répond pas."
    public let appTimedOut = "l’app ne répond pas (délai dépassé)."
    public let appUnreadableReply = "réponse illisible de l’app."
    public let appUnreachable = "l’app est injoignable."
    public let appUnexpectedReply = "réponse inattendue de l’app."
    public let jsonWriteFailed = "impossible d’écrire le JSON."

    // MARK: Control replies

    public let requestTooLong = "Requête trop longue."
    public let requestIncomplete = fr("Requête incomplète : délai dépassé.")
    public let requestInvalid = "Requête invalide."
    public let replyUnreadable = "Réponse illisible."
    public let unknownRequest = "Requête inconnue."
    public let appQuitting = "\(app) est en train de quitter."
    public var permissionMissingReply: String {
        fr("La règle d’autorisation n’est pas installée : ouvrez \(app) et cliquez sur « \(lidAwakeDetail(.needsPermission)) ».")
    }
    public let dryRunRequiredReply =
        fr("Cette commande vise une instance dry-run, mais celle-ci tourne en mode réel : rien n’a été changé.")

    // MARK: Doctor notes

    public let dryRunNote = fr("Mode simulation : aucune action système n’est exécutée, tout est écrit dans le journal.")
    public let dryRunSudoersNote = "La règle sudoers n’est pas vérifiée en simulation (elle est supposée installée)."
    public let scanFailedNote =
        fr("Lecture des sessions impossible (~/.claude/sessions) : l’extinction attend tant que ça dure.")

    public func uncertainNote(_ count: Int) -> String {
        fr(count <= 1
            ? "Format de session non reconnu ou état inconnu pour 1 session Claude Code : l’extinction attend, et cette session n’est pas comptée comme agent."
            : "Format de session non reconnu ou état inconnu pour \(count) sessions Claude Code : l’extinction attend, et ces sessions ne sont pas comptées comme agents.")
    }

    public let idlePreventedNote = fr("Veille automatique empêchée : agents au travail.")
    public let idleOffNote =
        fr("La veille automatique n’est pas empêchée pendant le travail (réglage coupé : \(cli) awake idle on).")

    public func bootResetMissingNote(path: String) -> String {
        fr("Remise à zéro au démarrage absente (\(path)) : si le Mac s’éteint pendant que le capot fermé le tient éveillé, SleepDisabled reste à 1 jusqu’à ce que \(app) soit relancé. Réinstallez l’autorisation pour l’ajouter.")
    }

    public var sudoersMissingNote: String {
        fr("Règle sudoers absente : « \(lidAwakeSwitchTitle) » et l’extinction forcée ne fonctionneront pas. Cliquez sur « \(lidAwakeDetail(.needsPermission)) » dans \(app).")
    }

    public let notInstalledCopyNote = "Cette copie ne tourne pas depuis ~/Applications/\(app).app."

    // MARK: Uninstall cleanup

    public let stillRunning = fr("\(app) tourne encore : quittez-le avant le nettoyage.")
    public func ruleKept(_ path: String) -> String { fr("Règle sudoers conservée : ") + path }
    public func bootResetKept(_ path: String) -> String { fr("Remise à zéro au démarrage conservée : ") + path }

    public func adminWindowWillOpen(removing first: String, and second: String) -> String {
        "Une fenêtre administrateur va s’ouvrir pour retirer \(first) et \(second)."
    }

    public let removalCancelled = fr("Retrait annulé : la règle sudoers reste en place.")
    public let resetByHand = fr("SleepDisabled n’a pas pu être remis à 0. À faire à la main : sudo pmset -a disablesleep 0")

    // MARK: System

    public let installPrompt =
        "\(app) veut autoriser le mode capot fermé et l’extinction automatique sans redemander votre mot de passe."
    public let removePrompt = "\(app) veut retirer son autorisation du mode capot fermé et de l’extinction automatique."
}
