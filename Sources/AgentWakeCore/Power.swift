import Foundation

public enum ThermalLevel: String, Codable, Equatable, Sendable, CaseIterable {
    case nominal, fair, serious, critical

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }

    /// Serious or critical: the lid-awake guard releases.
    public var isHot: Bool { self == .serious || self == .critical }

    /// Nominal or fair: a thermal release may be re-acquired.
    public var hasCooledDown: Bool { !isHot }

    public var frenchLabel: String {
        switch self {
        case .nominal: "normale"
        case .fair: "tiède"
        case .serious: "élevée"
        case .critical: "critique"
        }
    }
}

/// Everything read from the system each tick, all without root.
public struct PowerReadings: Codable, Equatable, Sendable {
    public var onBattery: Bool
    /// Internal battery charge 0...100, nil when there is no battery or it cannot be read.
    public var batteryPercent: Int?
    public var thermal: ThermalLevel
    /// `AppleClamshellState` from `IOPMrootDomain`.
    public var lidClosed: Bool
    /// Actual `SleepDisabled` from `IOPMrootDomain` (not what we asked for).
    public var sleepDisabled: Bool

    public init(
        onBattery: Bool, batteryPercent: Int?, thermal: ThermalLevel, lidClosed: Bool,
        sleepDisabled: Bool
    ) {
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.thermal = thermal
        self.lidClosed = lidClosed
        self.sleepDisabled = sleepDisabled
    }

    /// Safe neutral value before the first read: on AC, cool, lid open, sleep allowed.
    public static let unknown = PowerReadings(
        onBattery: false, batteryPercent: nil, thermal: .nominal, lidClosed: false,
        sleepDisabled: false
    )

    /// Footer line: "Secteur · 82 % · température normale".
    public var frenchSummary: String {
        var parts = [onBattery ? "Batterie" : "Secteur"]
        if let batteryPercent { parts.append("\(batteryPercent) %") }
        parts.append("température \(thermal.frenchLabel)")
        return parts.joined(separator: " · ")
    }
}

/// Whether the NOPASSWD sudoers rule `/etc/sudoers.d/agentwake` is usable.
public enum PrivilegeStatus: String, Codable, Equatable, Sendable {
    case installed, missing, unknown
}

/// Result of probing the shutdown Apple event without prompting.
public enum AppleEventPermission: String, Codable, Equatable, Sendable {
    case granted
    case denied
    /// Would need an Automation consent prompt.
    case wouldPrompt
    case unknown
}

/// What arming did about the Automation consent the graceful shutdown needs.
public enum AutomationConsent: String, Codable, Equatable, Sendable {
    case granted
    /// The macOS consent dialog was opened and waits for the owner.
    case requested
    case denied
    case unknown

    /// The owner-facing sentence for a consent that is missing or refused, nil otherwise. The same
    /// words go under the shutdown switch, in the arm reply and (adapted) in doctor.
    public var warning: String? {
        switch self {
        case .requested: Self.requestedWarning
        case .denied: Self.deniedWarning
        case .granted, .unknown: nil
        }
    }

    public static let requestedWarning = "autorisation d’automatisation demandée : répondez à la fenêtre"
    public static let deniedWarning =
        "autorisation refusée : veille à la place (extinction forcée si la règle sudoers est installée). Réglages > Confidentialité > Automatisation"
    /// Doctor, before any arm has asked.
    public static let notYetAskedNote =
        "Autorisation d’automatisation pas encore accordée : elle sera demandée quand vous armerez l’extinction. Sans elle, veille à la place (extinction forcée si la règle sudoers est installée)."
    public static let deniedNote =
        "Autorisation d’automatisation refusée : l’extinction mettra le Mac en veille à la place (extinction forcée si la règle sudoers est installée). Pour l’accorder : Réglages > Confidentialité et sécurité > Automatisation."
}

public enum LoginItemStatus: String, Codable, Equatable, Sendable {
    case enabled, disabled, unknown
}
