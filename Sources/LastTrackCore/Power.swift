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
    /// A battery is known to exist (or the Mac runs on battery) but its source or charge could not
    /// be read. Always false on a Mac without a battery. A hold is released after
    /// `Tunables.batteryUnreadableTicks` such readings in a row.
    public var batteryUnreadable: Bool
    /// A display other than the built-in one is connected (read without privilege). With one, a
    /// closing lid does not lock the screen (`Settings.lockOnLidClose`): the Mac is in use.
    public var externalDisplayConnected: Bool

    public init(
        onBattery: Bool, batteryPercent: Int?, thermal: ThermalLevel, lidClosed: Bool,
        sleepDisabled: Bool, batteryUnreadable: Bool = false, externalDisplayConnected: Bool = false
    ) {
        self.externalDisplayConnected = externalDisplayConnected
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.thermal = thermal
        self.lidClosed = lidClosed
        self.sleepDisabled = sleepDisabled
        self.batteryUnreadable = batteryUnreadable
    }

    private enum CodingKeys: String, CodingKey {
        case onBattery, batteryPercent, thermal, lidClosed, sleepDisabled, batteryUnreadable, externalDisplayConnected
    }

    /// `batteryUnreadable` and `externalDisplayConnected` are optional on the wire: a report from
    /// an older app lacks them.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        onBattery = try c.decode(Bool.self, forKey: .onBattery)
        batteryPercent = try c.decodeIfPresent(Int.self, forKey: .batteryPercent)
        thermal = try c.decode(ThermalLevel.self, forKey: .thermal)
        lidClosed = try c.decode(Bool.self, forKey: .lidClosed)
        sleepDisabled = try c.decode(Bool.self, forKey: .sleepDisabled)
        batteryUnreadable = try c.decodeIfPresent(Bool.self, forKey: .batteryUnreadable) ?? false
        externalDisplayConnected = try c.decodeIfPresent(Bool.self, forKey: .externalDisplayConnected) ?? false
    }

    /// Safe neutral value before the first read: on AC, cool, lid open, sleep allowed.
    public static let unknown = PowerReadings(
        onBattery: false, batteryPercent: nil, thermal: .nominal, lidClosed: false,
        sleepDisabled: false
    )

    /// Footer line in the current language: "Power adapter · 82% · temperature normal".
    public var summary: String {
        L10n.current.powerSummary(onBattery: onBattery, percent: batteryPercent, unreadable: batteryUnreadable, thermal: thermal)
    }
}

/// Whether the NOPASSWD sudoers rule `/etc/sudoers.d/lasttrack` is usable.
public enum PrivilegeStatus: String, Codable, Equatable, Sendable {
    case installed, missing, unknown
}

/// Why the permission could not be installed, for the line under the lid-closed switch. A cancelled
/// administrator prompt is not a problem: the owner chose it.
public enum PrivilegeInstallProblem: Equatable, Sendable {
    /// The login name cannot be written into the sudoers rule.
    case invalidUserName(String)
    /// The home folder cannot be written into the boot-reset daemon.
    case invalidHomeFolder
    /// The rule was written but sudo still refuses the pmset write.
    case ruleNotActive
    /// The administrator prompt ended with this exit status.
    case promptFailed(status: Int32)
    case unexpected

    /// Nil for a cancelled prompt.
    public init?(_ error: any Error) {
        switch error as? PowerControlError {
        case .userCancelled: return nil
        case .invalidUserName(let name): self = .invalidUserName(name)
        case .invalidHomeFolder: self = .invalidHomeFolder
        case .ruleNotActive, .permissionMissing: self = .ruleNotActive
        case .commandFailed(_, let status): self = .promptFailed(status: status)
        case nil: self = .unexpected
        }
    }

    /// The short owner-facing sentence for the panel, in the current language.
    public var line: String { L10n.current.privilegeInstallProblem(self) }

    /// The complete sentence, with the rule, in the current language.
    public var detail: String { L10n.current.privilegeInstallDetail(self) }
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

    /// The owner-facing sentence for a consent that is missing or refused, nil otherwise (an
    /// unread consent is worded by `notGrantedWarning`, since a dry run reports it too). The same
    /// words go under the shutdown switch, in the arm reply and (adapted) in doctor.
    public var warning: String? {
        switch self {
        case .requested: Self.requestedWarning
        case .denied: Self.deniedWarning
        case .granted, .unknown: nil
        }
    }

    public static var requestedWarning: String { L10n.current.consentRequested }
    public static var deniedWarning: String { L10n.current.consentDenied }
    /// The consent could not be read: it is treated as not granted.
    public static var notGrantedWarning: String { L10n.current.consentNotGranted }
    /// Doctor, before any arm has asked.
    public static var notYetAskedNote: String { L10n.current.consentNotYetAskedNote }
    public static var deniedNote: String { L10n.current.consentDeniedNote }
}

public enum LoginItemStatus: String, Codable, Equatable, Sendable {
    case enabled, disabled, unknown
}
