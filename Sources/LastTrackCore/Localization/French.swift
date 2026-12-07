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

/// A no-break space written inside a string, where a number must stay with its unit or a short
/// parenthesis must stay in one piece.
private let nbsp = FrenchTypography.noBreakSpace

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
    public let standbyInvite = "Lancez un agent de code et il apparaîtra ici."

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

    public func privilegeInstallProblem(_ problem: PrivilegeInstallProblem) -> String {
        switch problem {
        case .invalidUserName(let name):
            fr("L’autorisation n’a pas pu être installée : le nom de compte « \(name) » ne convient pas à la règle sudoers.")
        case .invalidHomeFolder:
            fr("L’autorisation n’a pas pu être installée : le dossier personnel ne convient pas à la règle sudoers.")
        case .ruleNotActive, .promptFailed, .unexpected: privilegeInstallDetail(problem)
        }
    }

    public func privilegeInstallDetail(_ problem: PrivilegeInstallProblem) -> String {
        let reason = switch problem {
        case .invalidUserName(let name):
            "le nom de compte « \(name) » ne peut pas figurer dans la règle sudoers. Il doit commencer par une lettre ou « _ », puis ne compter que des lettres a–z et A–Z, des chiffres, « _ », « - » et « . », 255 caractères au plus. Un nom qui commence par une majuscule et ne contient que des majuscules, des chiffres et « _ » (comme « ADMIN ») est refusé, de même que les mots-clés de sudoers comme « Defaults »."
        case .invalidHomeFolder:
            "le chemin du dossier personnel est inutilisable : il doit commencer par « / » et ne contenir ni apostrophe droite, ni caractère de contrôle, ni élément « . », « .. » ou vide (« // »)."
        case .ruleNotActive: "la règle a été écrite, mais sudo ne l’utilise pas."
        case .promptFailed(let status): "la demande administrateur a échoué (code \(status))."
        case .unexpected: "erreur inattendue, voir le journal."
        }
        return fr("L’autorisation n’a pas pu être installée : " + reason)
    }

    public let olderRuleLine =
        fr("L’autorisation d’une version précédente permet aussi à n’importe quelle app d’éteindre le Mac sans mot de passe. Réinstallez-la pour retirer ce droit.")

    public let resetSleepHelp = "Ouvre la demande administrateur qui remet SleepDisabled à 0"
    public let permissionNeededAccessibility = "Autorisation requise"
    public let cancelSleepAccessibility = "Annuler la mise en veille"
    public let controlSocketUnavailable =
        fr("Commande \(cli) indisponible : le socket de contrôle n’a pas pu être ouvert. Relancez \(app).")
    public let loginItemRefusedLine =
        fr("Pour se lancer au démarrage, \(app) doit rester au même endroit : déplacez-le d’abord dans le dossier Applications.")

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
        case .releasedTimeLimit: fr("coupé : durée maximale atteinte")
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
    public let stuckReinstallAction = "Réinstaller l’autorisation"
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

    public let consentRequested =
        fr("Autorisation d’automatisation demandée : répondez à la fenêtre. Sans elle, le Mac se mettra en veille au lieu de s’éteindre.")
    public let consentDenied =
        fr("Autorisation d’automatisation refusée : le Mac se mettra en veille au lieu de s’éteindre. Réglages Système > Confidentialité et sécurité > Automatisation")
    public let consentNotGranted =
        fr("Autorisation d’automatisation non accordée : le Mac se mettra en veille au lieu de s’éteindre. Réglages Système > Confidentialité et sécurité > Automatisation")
    public let consentNotYetAskedNote =
        fr("Autorisation d’automatisation pas encore accordée : elle sera demandée quand vous armerez l’extinction. Sans elle, le Mac se met en veille au lieu de s’éteindre.")
    public let consentDeniedNote =
        fr("Autorisation d’automatisation refusée : le Mac se mettra en veille au lieu de s’éteindre. Pour l’accorder : Réglages Système > Confidentialité et sécurité > Automatisation.")

    // MARK: Countdown panel

    public func countdownTitle(pending: Bool) -> String { pending ? "Mise en veille du Mac" : "Extinction du Mac" }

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

    public let helpSummary = "voir les agents de code au travail (Claude Code, Codex et autres) et piloter \(app)."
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
        HelpEntry("shutdown arm [--grace <secondes>] [--action shutdown|sleep]", [
            fr("quand le dernier agent a fini, lancer l’action de fin"),
            fr("réglée (extinction par défaut) ; --action la choisit et la garde"),
        ]),
        HelpEntry("shutdown disarm", ["désarmer l’extinction"]),
        HelpEntry("shutdown cancel", ["annuler un compte à rebours en cours (et désarmer)"]),
        HelpEntry("hold on|off", ["garder le Mac éveillé sans agent, jusqu’à l’arrêt"]),
        HelpEntry("hold for <durée>", [fr("pour un temps : 30m, 2h, 1h30m (24h au plus)")]),
        HelpEntry("hold until <HH:MM>", ["jusqu’à cette heure, aujourd’hui ou demain"]),
        HelpEntry("config list [--json]", ["tous les réglages et leur valeur"]),
        HelpEntry("config get <clé> [--json]", ["un réglage"]),
        HelpEntry("config set <clé> <valeur>", ["changer un réglage (mêmes règles que la fenêtre Réglages)"]),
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
        HelpEntry("--action", [
            fr("ce que fait l’interrupteur à zéro : shutdown ou sleep. Devient le réglage ;"),
            "sans cette option, le réglage enregistré s’applique.",
        ]),
        HelpEntry("--timeout", ["abandonne l’attente après ce nombre de secondes (sortie 1)."]),
        HelpEntry("--dry-run", [
            "parle à une instance lancée avec \(LastTrackVersion.appExecutableName) --dry-run (son propre socket),",
            "jamais à l’app installée ; sans instance dry-run, sortie 1. Aussi \(DryRun.environmentKey)=1.",
            "En dry run, \(LastTrackPaths.supportDirectoryOverrideKey) désigne le dossier de cette instance.",
        ].map(fr)),
    ]
    public let helpSections = [
        HelpSection("SANS L’APP", [
            "status, agents et wait fonctionnent seuls : ils lisent l’état des agents eux-mêmes",
            "et affichent « app non lancée ». Les interrupteurs ont besoin de l’app, lancée si elle",
            "est installée dans ~/Applications. doctor sans l’app n’affiche que ce que le CLI sait.",
            "config list et config get lisent le fichier de réglages ; config set a besoin de l’app.",
        ].map(fr)),
        HelpSection("LANGUE", [
            "La première de vos langues préférées que parle \(app) (anglais, français), sinon l’anglais.",
            "Pour choisir : \(Language.environmentKey)=en|fr pour une commande, ou pour l’app et le CLI à la fois :",
            "defaults write \(LastTrackVersion.bundleIdentifier) \(Language.defaultsKey) en   (defaults delete pour revenir)",
        ].map(fr)),
        HelpSection("ATTENTION", [
            "shutdown arm éteint vraiment le Mac après le dernier agent. À n’armer que sur demande.",
            "hold garde le Mac éveillé jusqu’à la fin, avec ou sans agent.",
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
    public let rowEndActionSleep = "Mise en veille"
    public let rowLidClosed = "Capot fermé"
    public let rowIdleSleep = "Veille auto"
    public let rowPower = "Énergie"
    public let pendingFallbackHint = fr("pour l’empêcher : \(cli) shutdown cancel")
    public let nobodyAtWorkSentence = "Personne au travail."

    public func sessionCount(_ count: Int) -> String { "\(count) \(plural(count, "session", "sessions"))" }

    public let scanFailed = "lecture des sessions impossible"

    public func uncertainSessions(_ count: Int) -> String {
        fr("\(count) \(plural(count, "session", "sessions")) à l’état inconnu (\(plural(count, "figée", "figées")), ou format de fichier non reconnu)")
    }

    public func shutdownHeldOff(_ reasons: String) -> String { fr("\(reasons) : l’extinction attend") }
    public func sleepHeldOff(_ reasons: String) -> String { fr("\(reasons) : la mise en veille attend") }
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
        case .denied: fr("refusé : le Mac se met en veille au lieu de s’éteindre")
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
        case .actionOnlyWithArm: "--action ne s’utilise qu’avec « shutdown arm »."
        case .actionExpects(let got): "--action attend shutdown ou sleep, pas « \(got) »."
        case .holdExpects(nil): "« hold » attend on, off, for <durée> ou until <HH:MM>."
        case .holdExpects(let got?): "« hold » attend on, off, for <durée> ou until <HH:MM>, pas « \(got) »."
        case .holdDuration(let got): "« hold for » attend une durée de 1m à 24h, comme 2h ou 1h30m, pas « \(got) »."
        case .holdClock(let got): "« hold until » attend une heure comme 23:30, pas « \(got) »."
        case .configExpects(nil): "« config » attend list, get ou set."
        case .configExpects(let got?): "« config » attend list, get ou set, pas « \(got) »."
        case .config(let error): configProblem(error)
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
            ? "1 session à l’état inconnu (figée sur « occupée » sans que rien ne bouge, ou format de fichier non reconnu) : l’extinction attend, et cette session n’est pas comptée comme agent."
            : "\(count) sessions à l’état inconnu (figées sur « occupée » sans que rien ne bouge, ou format de fichier non reconnu) : l’extinction attend, et ces sessions ne sont pas comptées comme agents.")
    }

    public let idlePreventedNote = fr("Veille automatique empêchée : agents au travail.")
    public let idleOffNote =
        fr("La veille automatique n’est pas empêchée pendant le travail (réglage coupé : \(cli) awake idle on).")

    public func skippedClaudeRootNote(path: String) -> String {
        fr("Non lu : \(path), un dossier Claude Code dans un emplacement que macOS protège ou hors de votre dossier personnel. Ses sessions sont suivies par leur processus seulement ; pour le lire quand même, ajoutez-le dans les Réglages.")
    }

    public func skippedCodexRootNote(path: String) -> String {
        fr("Non lu : \(path), un dossier Codex dans un emplacement que macOS protège ou hors de votre dossier personnel. Le Codex qui s’en sert est suivi par son processus seulement.")
    }

    public func bootResetMissingNote(path: String) -> String {
        fr("Remise à zéro au démarrage absente (\(path)) : si le Mac s’éteint pendant que le capot fermé le tient éveillé, SleepDisabled reste à 1 jusqu’à ce que \(app) soit relancé. Réinstallez l’autorisation pour l’ajouter.")
    }

    public var olderRuleNote: String {
        fr("La règle sudoers d’une version précédente autorise aussi /sbin/shutdown -h now sans mot de passe, dont \(app) ne se sert plus : n’importe quel processus de ce compte peut éteindre le Mac sur-le-champ, sans rien enregistrer. Cliquez sur « \(stuckReinstallAction) » dans \(app) pour la retirer.")
    }

    public var sudoersMissingNote: String {
        fr("Règle sudoers absente : « \(lidAwakeSwitchTitle) » ne fonctionnera pas. Cliquez sur « \(lidAwakeDetail(.needsPermission)) » dans \(app).")
    }

    public let notInstalledCopyNote =
        fr("Cette copie ne peut pas être lancée au démarrage : elle tourne depuis un dossier de compilation, une image disque ou un emplacement temporaire. Déplacez \(app) dans le dossier Applications.")

    public func loginItemMissingNote(path: String) -> String {
        fr("« \(launchAtLoginMenuItem) » pointe vers \(path), qui n’existe plus. Réactivez-le pour viser cette copie.")
    }

    public func loginItemOtherCopyNote(path: String) -> String {
        fr("« \(launchAtLoginMenuItem) » pointe vers une autre copie de \(app) : \(path). Réactivez-le pour utiliser cette copie.")
    }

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
        "\(app) veut autoriser le mode capot fermé sans redemander votre mot de passe."
    public let removePrompt = "\(app) veut retirer son autorisation du mode capot fermé."

    // MARK: End action

    public func endActionSwitchTitle(_ action: EndAction) -> String {
        switch action {
        case .shutdown: shutdownSwitchTitle
        case .sleep: "Mettre en veille quand tout est fini"
        }
    }

    public func endActionSelectorLabel(_ action: EndAction) -> String {
        switch action {
        case .shutdown: "Éteindre"
        case .sleep: "Veille"
        }
    }

    public func endActionName(_ action: EndAction) -> String {
        switch action {
        case .shutdown: "éteindre"
        case .sleep: "mettre en veille"
        }
    }

    public let endActionSelectorAccessibility = "Action de fin"

    public func endActionDetail(_ display: ShutdownDisplay, action: EndAction) -> String {
        guard action == .sleep else { return shutdownDetail(display) }
        return switch display {
        case .disarmed: "désarmé"
        case .waitingForAgent: "armé, attend un agent"
        case .armed(let grace): "armé, veille \(ElapsedFormatter.duration(seconds: grace)) après le dernier agent"
        case .countdown(let secondsLeft): "veille dans \(secondsLeft) s"
        }
    }

    public func waitingHoldEndActionDetail(remaining: String, grace: String, action: EndAction) -> String {
        guard action == .sleep else { return waitingHoldShutdownDetail(remaining: remaining, grace: grace) }
        return "armé, attend la fin de l’attente (encore \(remaining)), puis veille après \(grace)"
    }

    public func endActionArmedReminder(_ action: EndAction) -> String {
        switch action {
        case .shutdown: shutdownArmedReminder
        case .sleep: fr("Le Mac se mettra en veille après le dernier agent. Pour annuler : \(cli) shutdown disarm")
        }
    }

    public func sleepCountdownSubtitle(dryRun: Bool) -> String {
        dryRun ? fr("Tous les agents ont fini. Simulation : rien ne sera mis en veille.") : "Tous les agents ont fini."
    }

    public let endActionLocked = "L’action de fin ne peut pas changer pendant le compte à rebours."
    public let notificationsNeedSettingsReply =
        fr("Activez les notifications la première fois dans la fenêtre Réglages : c’est là que macOS doit être interrogé.")

    // MARK: Manual hold

    public let manualHoldBadge = "Maintien éveillé"

    public func manualHoldAccessibility(remaining: String?) -> String {
        remaining.map { "maintien éveillé, encore \($0)" } ?? "maintien éveillé jusqu’à l’arrêt"
    }

    public func manualHoldDetail(remaining: String?) -> String {
        remaining.map { "actif, encore \($0)" } ?? "actif jusqu’à l’arrêt"
    }

    public let manualHoldOff = "inactif"
    public let rowManualHold = "Maintien éveillé"
    public let manualHoldMenu = "Maintenir éveillé"

    public func manualHoldForHours(_ hours: Int) -> String {
        "Pendant \(hours) \(plural(hours, "heure", "heures"))"
    }

    public let manualHoldUntilTime = "Jusqu’à une heure précise…"
    public let manualHoldUntilOff = "Jusqu’à l’arrêt"
    public let manualHoldStop = "Arrêter le maintien éveillé"
    public let manualHoldClockPrompt = "Maintenir éveillé jusqu’à"
    public let manualHoldClockConfirm = "Démarrer"

    // MARK: Agents and rows

    public func agentKindBadge(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "CLAUDE"
        case .codex: "CODEX"
        case .other: "AUTRE"
        }
    }

    public func agentKindMark(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "Claude"
        case .codex: "Codex"
        case .other: "Autre"
        }
    }

    public func agentKindName(_ kind: AgentKind) -> String {
        switch kind {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .other: "autre agent"
        }
    }

    public let processOnlyNote = "suivi par son processus"
    public func profileAccessibility(_ profile: String) -> String { "profil \(profile)" }
    public let showOwnerAppAction = "Afficher son app"
    public let noLimit = "sans limite"
    public func lidCapNote(hours: Int) -> String { fr(hours == 0 ? "sans limite de durée" : "limite de \(hours) h") }
    public let displayHeldLine = fr("écran maintenu allumé : agents au travail")

    // MARK: Notifications

    public func notificationTitle(_ event: NotificationEvent) -> String {
        switch event {
        case .allAgentsFinished: "Tous les agents ont fini"
        case .sessionWaiting: "Une session vous attend"
        case .lidHoldReleased: "Maintien capot fermé coupé"
        case .endActionCancelled(.shutdown, _): "Extinction retenue"
        case .endActionCancelled(.sleep, _): "Mise en veille retenue"
        }
    }

    public func notificationBody(_ event: NotificationEvent, name: String?) -> String {
        let delay = ElapsedFormatter.duration(seconds: Tunables.waitingNotificationDelay)
        let canSleep = "le Mac peut se mettre en veille capot fermé."
        let stopped = "le compte à rebours s’arrête et l’interrupteur reste armé."
        let text = switch event {
        case .allAgentsFinished: "Plus rien n’est au travail."
        case .sessionWaiting:
            name.map { "Une session dans « \($0) » attend votre réponse depuis \(delay)." } ?? "Une session attend votre réponse depuis \(delay)."
        case .lidHoldReleased(.battery(let percent?)): "Batterie à \(percent) % : \(canSleep)"
        case .lidHoldReleased(.battery(nil)): "Batterie illisible : \(canSleep)"
        case .lidHoldReleased(.thermal): "Mac trop chaud : \(canSleep)"
        case .lidHoldReleased(.timeLimit(let hours)): "Durée maximale de \(hours) h atteinte : \(canSleep)"
        case .endActionCancelled(_, .uncertainSession): "L’état d’une session est inconnu : \(stopped)"
        case .endActionCancelled(_, .scanFailed): "Les sessions sont illisibles : \(stopped)"
        case .endActionCancelled(_, .sleepBlocked): "La veille est toujours désactivée sur ce Mac : il reste éveillé et l’interrupteur est éteint."
        }
        return fr(text)
    }

    public let notificationHint = "Être prévenu quand tous les agents ont fini."
    public let notificationHintAction = "Activer"
    public let notificationHintDismiss = "Plus tard"

    public func notificationAuthorizationStatus(_ authorization: NotificationAuthorization) -> String {
        switch authorization {
        case .notDetermined: fr("pas encore demandée : activer les notifications la demande à macOS")
        case .authorized: "autorisées"
        case .denied: fr("refusées par macOS : Réglages Système > Notifications")
        case .unavailable: "indisponibles pour cette copie de l’app"
        }
    }

    public let notificationsRefusedLine =
        fr("macOS a refusé les notifications de \(app). Pour les autoriser : Réglages Système > Notifications.")
    public let rowNotifications = "Notifications"

    // MARK: Settings window and config

    public let settingsMenuItem = "Réglages…"
    public let settingsWindowTitle = "Réglages de \(app)"

    public func configSectionTitle(_ section: ConfigSection) -> String {
        switch section {
        case .endAction: "QUAND TOUT EST FINI"
        case .power: "VEILLE ET ÉNERGIE"
        case .notifications: "NOTIFICATIONS"
        case .agents: "AGENTS"
        case .general: "GÉNÉRAL"
        }
    }

    public func configTitle(_ key: ConfigKey) -> String {
        switch key {
        case .endAction: "Quand tout est fini"
        case .grace: "Attente avant le compte à rebours"
        case .batteryFloor: "Seuil de batterie"
        case .waitingPatience: "Patience envers les sessions en attente"
        case .lidHoldCapHours: "Durée maximale capot fermé"
        case .keepAwakeWhileWorking: idleSleepSettingName
        case .keepDisplayOn: "Garder l’écran allumé pendant le travail"
        case .lockOnLidClose: "Verrouiller l’écran à la fermeture du capot"
        case .countdownSound: "Son du compte à rebours"
        case .notifications: "Notifications"
        case .notifyAllDone: "Tous les agents ont fini"
        case .notifyWaiting: "Une session vous attend"
        case .notifyLidReleased: "Le maintien capot fermé est coupé"
        case .notifyEndActionCancelled: "Une sécurité arrête le compte à rebours"
        case .notificationsHideNames: "Masquer le nom des projets"
        case .customAgentNames: "Autres commandes d’agent"
        case .extraClaudeRoots: "Autres dossiers Claude Code"
        case .language: "Langue"
        }
    }

    public let endActionRowLabel = "Action"

    public func configHelp(_ key: ConfigKey) -> String? {
        switch key {
        case .grace: "Temps sans agent au travail avant le compte à rebours de 60\(nbsp)s."
        case .batteryFloor: "Sur batterie sous cette charge, rien n’est maintenu éveillé (pourcentage)."
        case .waitingPatience: "Durée pendant laquelle une session qui attend votre réponse compte encore comme du travail."
        case .lidHoldCapHours: fr("Le maintien capot fermé s’arrête après ce nombre d’heures (0 :\(nbsp)sans\(nbsp)limite).")
        case .keepDisplayOn: "Seulement capot ouvert."
        case .lockOnLidClose: "Quand le maintien capot fermé est actif et qu’aucun écran externe n’est branché."
        case .notifications: "macOS demande l’autorisation la première fois que vous l’activez."
        case .customAgentNames: "Noms de commande à suivre par leur processus, en plus de la liste intégrée."
        case .extraClaudeRoots: "Dossiers utilisés avec CLAUDE_CONFIG_DIR, \(Settings.maxExtraClaudeRoots)\(nbsp)au\(nbsp)plus."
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
        case (.batteryFloor, .number(let percent)): fr("\(Int(percent)) %")
        case (.lidHoldCapHours, .number(let hours)): hours == 0 ? noLimit : "\(Int(hours)) h"
        case (_, .list(let entries)): entries.isEmpty ? listEmpty : entries.joined(separator: ", ")
        default: value.cliText
        }
    }

    public func languageChoiceName(_ language: Language?) -> String {
        switch language {
        case nil: "Système"
        case .english: "English"
        case .french: "Français"
        }
    }

    public let listEmpty = "aucun"
    public let addEntry = "Ajouter"
    public let removeEntry = "Retirer"

    public func configProblem(_ error: ConfigError) -> String {
        func number(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
        let text = switch error {
        case .unknownKey(let key): "Réglage inconnu : \(key). La liste : \(cli) config list."
        case .expectsOnOff(let key): "« \(key.rawValue) » attend on ou off."
        case .expectsNumber(let key, let min, let max) where key.kind.isSeconds:
            "« \(key.rawValue) » attend un nombre entier de secondes de \(number(min)) à \(number(max))."
        case .expectsNumber(let key, let min, let max):
            "« \(key.rawValue) » attend un nombre entier de \(number(min)) à \(number(max))."
        case .expectsChoice(let key, let choices): "« \(key.rawValue) » attend l’un de ces mots : \(choices.joined(separator: ", "))."
        case .tooManyEntries(let key, let max): "« \(key.rawValue) » accepte \(max) entrées au plus."
        case .invalidEntry(.extraClaudeRoots, let entry): "« \(entry) » n’est pas un chemin de dossier : il doit commencer par / ou ~/."
        case .invalidEntry(let key, let entry):
            "« \(key.rawValue) » : « \(entry) » n’est pas un nom de commande (lettres, chiffres et . _ + -)."
        }
        return fr(text)
    }

    public func configListTitle(running: Bool) -> String {
        running ? "\(app) · réglages" : "\(app) · réglages (app non lancée, lus dans le fichier de réglages)"
    }

    public func notImplementedYet(_ what: String) -> String { fr("pas encore disponible : \(what).") }

    // MARK: Doctor additions

    public let rowClaudeRoots = "Dossiers Claude Code"
    public let rowPasswordAfterSleep = "Mot de passe après veille"

    public func passwordAfterSleep(_ immediately: Bool?) -> String {
        switch immediately {
        case true?: "demandé tout de suite"
        case false?: "demandé après un délai"
        case nil: "inconnu"
        }
    }

    public let lockWithoutPasswordNote =
        fr("« Verrouiller l’écran à la fermeture du capot » est activé, mais macOS attend avant de demander le mot de passe après la veille. Pour le demander tout de suite : Réglages Système > Écran verrouillé.")

    // MARK: Interface additions

    public func uncertainDisplayLine(_ count: Int, action: EndAction) -> String {
        let waits = action == .sleep ? "la mise en veille attend" : "l’extinction attend"
        return fr("\(count) \(plural(count, "session", "sessions")) à l’état inconnu : \(plural(count, "ne garde", "ne gardent")) rien éveillé, \(waits)")
    }

    public func configEntryPlaceholder(_ key: ConfigKey) -> String {
        key == .extraClaudeRoots ? "chemin du dossier" : "nom de commande"
    }

    public let manualHoldPreventsSleepLine = fr("veille automatique empêchée : maintien manuel")
    public let showOwnerAppHint = "Met au premier plan l’app qui fait tourner cette session"
}
