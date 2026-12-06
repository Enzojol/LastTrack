import Foundation

/// One request line on the control socket.
///
/// JSON shapes (one line each):
/// ```
/// {"cmd":"status"}
/// {"cmd":"setLidAwake","on":true}                  scope kept (it is "agents" after any "off")
/// {"cmd":"setLidAwake","on":true,"scope":"always"} scope "agents" | "always"
/// {"cmd":"setLidAwake","on":false}                 scope reset to "agents"
/// {"cmd":"setKeepAwakeWhileWorking","on":false}    idle-sleep prevention while agents work
/// {"cmd":"armShutdown"}                            grace from settings
/// {"cmd":"armShutdown","grace":300}                seconds
/// {"cmd":"armShutdown","action":"sleep"}           "shutdown" | "sleep"; also becomes the setting
/// {"cmd":"disarmShutdown"}
/// {"cmd":"cancelCountdown"}
/// {"cmd":"startManualHold"}                        until turned off
/// {"cmd":"startManualHold","seconds":7200}         60 to 86400
/// {"cmd":"startManualHold","until":"2026-12-06T23:30:00Z"}   at most 24 h ahead
/// {"cmd":"stopManualHold"}
/// {"cmd":"config"}                                 read-only: every setting (`ConfigReport`)
/// {"cmd":"setConfig","key":"grace","value":300}    one setting, validated (`ConfigAssignment`)
/// {"cmd":"doctor"}
/// {"cmd":"armShutdown","requireDryRun":true}       any switching request; see `requiringDryRun`
/// {"cmd":"status","language":"fr"}                 any request; see `ControlWire.language(of:)`
/// ```
public indirect enum ControlRequest: Codable, Equatable, Sendable {
    case status
    case setLidAwake(on: Bool, scope: LidAwakeScope?)
    case setKeepAwakeWhileWorking(on: Bool)
    case armShutdown(grace: TimeInterval?, action: EndAction? = nil)
    case disarmShutdown
    case cancelCountdown
    case startManualHold(ManualHoldSpan)
    case stopManualHold
    /// Read-only: the settings, answered with `ControlResponse.config`.
    case config
    case setConfig(ConfigAssignment)
    case doctor
    /// A switching request sent by `lasttrack --dry-run`: an instance that is not a dry run must
    /// refuse it. On the wire it is the inner request plus `"requireDryRun":true`; a missing field
    /// decodes as false (the plain request).
    case requiringDryRun(ControlRequest)

    private enum CodingKeys: String, CodingKey { case cmd, on, scope, grace, action, seconds, until, key, value, requireDryRun }

    /// The request as a dry-run CLI sends it: switching requests are wrapped, read-only ones are not.
    public func requiringDryRun() -> ControlRequest {
        isSwitching ? .requiringDryRun(unwrapped) : self
    }

    /// The request without the dry-run requirement.
    public var unwrapped: ControlRequest {
        if case .requiringDryRun(let inner) = self { return inner.unwrapped }
        return self
    }

    public var requireDryRun: Bool {
        if case .requiringDryRun = self { return true }
        return false
    }

    /// True for every request that changes a switch.
    public var isSwitching: Bool { unwrapped.userCommand != nil }

    /// The request's `cmd`, for a log line or a reply; carries no value.
    public var name: String {
        switch unwrapped {
        case .status: "status"
        case .setLidAwake: "setLidAwake"
        case .setKeepAwakeWhileWorking: "setKeepAwakeWhileWorking"
        case .armShutdown: "armShutdown"
        case .disarmShutdown: "disarmShutdown"
        case .cancelCountdown: "cancelCountdown"
        case .startManualHold: "startManualHold"
        case .stopManualHold: "stopManualHold"
        case .config: "config"
        case .setConfig: "setConfig"
        case .doctor: "doctor"
        case .requiringDryRun: "requiringDryRun"
        }
    }

    public init(from decoder: any Decoder) throws {
        let plain = try Self.decodePlain(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let requireDryRun = try c.decodeIfPresent(Bool.self, forKey: .requireDryRun) ?? false
        self = requireDryRun ? plain.requiringDryRun() : plain
    }

    private static func decodePlain(from decoder: any Decoder) throws -> ControlRequest {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let cmd = try c.decode(String.self, forKey: .cmd)
        switch cmd {
        case "status": return .status
        case "setLidAwake":
            return .setLidAwake(
                on: try c.decode(Bool.self, forKey: .on),
                scope: try c.decodeIfPresent(LidAwakeScope.self, forKey: .scope))
        case "setKeepAwakeWhileWorking":
            return .setKeepAwakeWhileWorking(on: try c.decode(Bool.self, forKey: .on))
        case "armShutdown":
            let grace = try c.decodeIfPresent(TimeInterval.self, forKey: .grace)
            if let grace, !Settings.graceRange.contains(grace) {
                throw DecodingError.dataCorruptedError(
                    forKey: .grace, in: c, debugDescription: "grace out of range \(Settings.graceRange)")
            }
            return .armShutdown(grace: grace, action: try c.decodeIfPresent(EndAction.self, forKey: .action))
        case "disarmShutdown": return .disarmShutdown
        case "cancelCountdown": return .cancelCountdown
        case "startManualHold":
            if let seconds = try c.decodeIfPresent(TimeInterval.self, forKey: .seconds) {
                guard ManualHoldSpan.durationRange.contains(seconds) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .seconds, in: c, debugDescription: "seconds out of range \(ManualHoldSpan.durationRange)")
                }
                return .startManualHold(.duration(seconds))
            }
            if let until = try c.decodeIfPresent(Date.self, forKey: .until) { return .startManualHold(.until(until)) }
            return .startManualHold(.untilTurnedOff)
        case "stopManualHold": return .stopManualHold
        case "config": return .config
        case "setConfig":
            let key = try c.decode(ConfigKey.self, forKey: .key)
            let value = try c.decode(ConfigValue.self, forKey: .value)
            do {
                return .setConfig(try ConfigAssignment(key, value))
            } catch {
                throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "invalid value for \(key.rawValue)")
            }
        case "doctor": return .doctor
        default:
            throw DecodingError.dataCorruptedError(forKey: .cmd, in: c, debugDescription: "unknown cmd \(cmd)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .status: try c.encode("status", forKey: .cmd)
        case .setLidAwake(let on, let scope):
            try c.encode("setLidAwake", forKey: .cmd)
            try c.encode(on, forKey: .on)
            try c.encodeIfPresent(scope, forKey: .scope)
        case .setKeepAwakeWhileWorking(let on):
            try c.encode("setKeepAwakeWhileWorking", forKey: .cmd)
            try c.encode(on, forKey: .on)
        case .armShutdown(let grace, let action):
            try c.encode("armShutdown", forKey: .cmd)
            try c.encodeIfPresent(grace, forKey: .grace)
            try c.encodeIfPresent(action, forKey: .action)
        case .disarmShutdown: try c.encode("disarmShutdown", forKey: .cmd)
        case .cancelCountdown: try c.encode("cancelCountdown", forKey: .cmd)
        case .startManualHold(let span):
            try c.encode("startManualHold", forKey: .cmd)
            switch span {
            case .duration(let seconds): try c.encode(seconds, forKey: .seconds)
            case .until(let date): try c.encode(date, forKey: .until)
            case .untilTurnedOff: break
            }
        case .stopManualHold: try c.encode("stopManualHold", forKey: .cmd)
        case .config: try c.encode("config", forKey: .cmd)
        case .setConfig(let assignment):
            try c.encode("setConfig", forKey: .cmd)
            try c.encode(assignment.key, forKey: .key)
            try c.encode(assignment.value, forKey: .value)
        case .doctor: try c.encode("doctor", forKey: .cmd)
        case .requiringDryRun(let inner):
            try inner.unwrapped.encode(to: encoder)
            try c.encode(true, forKey: .requireDryRun)
        }
    }

    /// The policy command behind a request; nil for read-only requests.
    public var userCommand: UserCommand? {
        switch self {
        case .status, .doctor, .config: nil
        case .setLidAwake(let on, let scope): .setLidAwake(on: on, scope: scope)
        case .setKeepAwakeWhileWorking(let on): .setKeepAwakeWhileWorking(on)
        case .armShutdown(let grace, let action): .armShutdown(grace: grace, action: action)
        case .disarmShutdown: .disarmShutdown
        case .cancelCountdown: .cancelCountdown
        case .startManualHold(let span): .startManualHold(span)
        case .stopManualHold: .stopManualHold
        case .setConfig(let assignment): .setConfig(assignment)
        case .requiringDryRun(let inner): inner.userCommand
        }
    }
}

public enum ControlErrorCode: String, Codable, Equatable, Sendable {
    /// Malformed or unknown request line.
    case badRequest
    /// The sudoers rule is missing for what was asked.
    case permissionMissing
    /// Refused for another reason given in the message.
    case refused
    case notImplemented
    case internalError

    public var exitCode: CLIExitCode {
        switch self {
        case .badRequest: .usage
        case .permissionMissing, .refused: .refused
        case .notImplemented, .internalError: .appUnreachable
        }
    }
}

public struct ControlFailure: Codable, Equatable, Sendable {
    public var code: ControlErrorCode
    /// Shown to the user as is, in the language the request asked for (English by default).
    public var message: String

    public init(code: ControlErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

/// One response line. Exactly one of `status`, `doctor`, `error` is non-null, except for the
/// `config` request, whose reply carries `config` with all three null, and `setConfig`, whose reply
/// carries the resulting `status` and `config`.
///
/// ```
/// {"doctor":null,"error":null,"ok":true,"status":{...StatusReport...}}
/// {"doctor":{...DoctorReport...},"error":null,"ok":true,"status":null}
/// {"doctor":null,"error":{"code":"permissionMissing","message":"..."},"ok":false,"status":null}
/// ```
/// Every request that changes a switch answers with the resulting status.
public struct ControlResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var status: StatusReport?
    public var doctor: DoctorReport?
    public var error: ControlFailure?
    /// Arm replies only: what arming did about the Automation consent.
    public var automationConsent: AutomationConsent?
    /// Arm replies only: a sentence to relay to the owner (consent requested or refused).
    public var warning: String?
    /// `config` and `setConfig` replies: every setting after the request.
    public var config: ConfigReport?

    public init(
        ok: Bool, status: StatusReport? = nil, doctor: DoctorReport? = nil, error: ControlFailure? = nil,
        automationConsent: AutomationConsent? = nil, warning: String? = nil, config: ConfigReport? = nil
    ) {
        self.config = config
        self.ok = ok
        self.status = status
        self.doctor = doctor
        self.error = error
        self.automationConsent = automationConsent
        self.warning = warning
    }

    public static func success(_ status: StatusReport) -> ControlResponse {
        ControlResponse(ok: true, status: status)
    }

    public static func success(_ doctor: DoctorReport) -> ControlResponse {
        ControlResponse(ok: true, doctor: doctor)
    }

    public static func failure(_ code: ControlErrorCode, _ message: String) -> ControlResponse {
        ControlResponse(ok: false, error: ControlFailure(code: code, message: message))
    }

    public static func success(_ config: ConfigReport) -> ControlResponse {
        ControlResponse(ok: true, config: config)
    }

    private enum CodingKeys: String, CodingKey { case ok, status, doctor, error, automationConsent, warning, config }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok)
        try c.encode(status, forKey: .status)
        try c.encode(doctor, forKey: .doctor)
        try c.encode(error, forKey: .error)
        try c.encodeIfPresent(automationConsent, forKey: .automationConsent)
        try c.encodeIfPresent(warning, forKey: .warning)
        try c.encodeIfPresent(config, forKey: .config)
    }
}

/// Output of `doctor`.
public struct DoctorReport: Codable, Equatable, Sendable {
    public var privilegeRule: PrivilegeStatus
    public var appleEventPermission: AppleEventPermission
    public var loginItem: LoginItemStatus
    public var appVersion: String
    public var cliVersion: String
    /// e.g. "26.6.1".
    public var macOSVersion: String
    /// From the newest session file's `version`, nil when no session is live.
    public var claudeVersion: String?
    public var dryRun: Bool
    /// The ownership flag exists: SleepDisabled = 1 was set by us.
    public var ownsSleepDisabled: Bool
    /// `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` exists (read-only check): a 1 of
    /// ours left by a crash or a power cut is reset at the next boot.
    public var bootResetInstalled: Bool
    /// Free-form remarks, in the language the request asked for (English by default).
    public var notes: [String]
    /// What the system says about notifications for the app; null when the app could not tell.
    public var notificationAuthorization: NotificationAuthorization?
    /// The Claude Code folders scanned (absolute paths), default first.
    public var claudeRoots: [String]
    /// The Mac asks for the password immediately after sleep or the screen saver; null when that
    /// cannot be read without privilege.
    public var passwordRequiredImmediately: Bool?

    public init(
        privilegeRule: PrivilegeStatus, appleEventPermission: AppleEventPermission,
        loginItem: LoginItemStatus, appVersion: String, cliVersion: String, macOSVersion: String,
        claudeVersion: String?, dryRun: Bool, ownsSleepDisabled: Bool, bootResetInstalled: Bool = false,
        notes: [String] = [], notificationAuthorization: NotificationAuthorization? = nil, claudeRoots: [String] = [],
        passwordRequiredImmediately: Bool? = nil
    ) {
        self.notificationAuthorization = notificationAuthorization
        self.claudeRoots = claudeRoots
        self.passwordRequiredImmediately = passwordRequiredImmediately
        self.bootResetInstalled = bootResetInstalled
        self.privilegeRule = privilegeRule
        self.appleEventPermission = appleEventPermission
        self.loginItem = loginItem
        self.appVersion = appVersion
        self.cliVersion = cliVersion
        self.macOSVersion = macOSVersion
        self.claudeVersion = claudeVersion
        self.dryRun = dryRun
        self.ownsSleepDisabled = ownsSleepDisabled
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case privilegeRule, appleEventPermission, loginItem, appVersion, cliVersion, macOSVersion
        case claudeVersion, dryRun, ownsSleepDisabled, bootResetInstalled, notes
        case notificationAuthorization, claudeRoots, passwordRequiredImmediately
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        privilegeRule = try c.decode(PrivilegeStatus.self, forKey: .privilegeRule)
        appleEventPermission = try c.decode(AppleEventPermission.self, forKey: .appleEventPermission)
        loginItem = try c.decode(LoginItemStatus.self, forKey: .loginItem)
        appVersion = try c.decode(String.self, forKey: .appVersion)
        cliVersion = try c.decode(String.self, forKey: .cliVersion)
        macOSVersion = try c.decode(String.self, forKey: .macOSVersion)
        claudeVersion = try c.decodeIfPresent(String.self, forKey: .claudeVersion)
        dryRun = try c.decode(Bool.self, forKey: .dryRun)
        ownsSleepDisabled = try c.decode(Bool.self, forKey: .ownsSleepDisabled)
        // An older app does not send it.
        bootResetInstalled = try c.decodeIfPresent(Bool.self, forKey: .bootResetInstalled) ?? false
        notes = try c.decode([String].self, forKey: .notes)
        notificationAuthorization = try c.decodeIfPresent(NotificationAuthorization.self, forKey: .notificationAuthorization)
        claudeRoots = try c.decodeIfPresent([String].self, forKey: .claudeRoots) ?? []
        passwordRequiredImmediately = try c.decodeIfPresent(Bool.self, forKey: .passwordRequiredImmediately)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(privilegeRule, forKey: .privilegeRule)
        try c.encode(appleEventPermission, forKey: .appleEventPermission)
        try c.encode(loginItem, forKey: .loginItem)
        try c.encode(appVersion, forKey: .appVersion)
        try c.encode(cliVersion, forKey: .cliVersion)
        try c.encode(macOSVersion, forKey: .macOSVersion)
        try c.encode(claudeVersion, forKey: .claudeVersion)
        try c.encode(dryRun, forKey: .dryRun)
        try c.encode(ownsSleepDisabled, forKey: .ownsSleepDisabled)
        try c.encode(bootResetInstalled, forKey: .bootResetInstalled)
        try c.encode(notes, forKey: .notes)
        try c.encode(notificationAuthorization, forKey: .notificationAuthorization)
        try c.encode(claudeRoots, forKey: .claudeRoots)
        try c.encode(passwordRequiredImmediately, forKey: .passwordRequiredImmediately)
    }
}

/// Line framing shared by server, client and the CLI's `--json` output:
/// sorted keys, ISO 8601 dates (UTC, seconds), no slash escaping, one line ending in "\n".
public enum ControlWire {
    /// Longer lines are rejected by both ends.
    public static let maxLineBytes = 1 << 20

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// JSON of `value` followed by a single "\n". JSON escapes newlines inside strings,
    /// so the line never contains another one.
    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        var data = try makeEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    /// Key of the optional request field naming the language of the reply's sentences.
    public static let languageKey = "language"

    /// A request line with the language its reply's sentences must be written in. Nil (the field
    /// is left out) means English, which keeps the reply the same whatever the sender's language.
    public static func encodeLine(_ request: ControlRequest, language: Language?) throws -> Data {
        guard let language else { return try encodeLine(request) }
        return try encodeLine(LocalizedRequest(request: request, language: language))
    }

    /// The request's own keys plus `language`.
    private struct LocalizedRequest: Encodable {
        let request: ControlRequest
        let language: Language

        private enum CodingKeys: String, CodingKey { case language }

        func encode(to encoder: any Encoder) throws {
            try request.encode(to: encoder)
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(language.rawValue, forKey: .language)
        }
    }

    /// The language a request line asks for; English when the field is absent or unknown.
    public static func language(of line: Data) -> Language {
        struct Field: Decodable { var language: String? }
        let field = try? decodeLine(Field.self, from: line)
        return field?.language.flatMap(Language.init(identifier:)) ?? .english
    }

    /// Accepts the line with or without its trailing "\n" (or "\r\n").
    public static func decodeLine<T: Decodable>(_ type: T.Type, from line: Data) throws -> T {
        var trimmed = line
        while let last = trimmed.last, last == 0x0A || last == 0x0D { trimmed.removeLast() }
        return try makeDecoder().decode(type, from: trimmed)
    }
}
