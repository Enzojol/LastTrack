import Foundation

/// The settings the Settings window and `lasttrack config` show and change, in one table: names
/// (the `UserDefaults` keys), kinds, defaults, ranges and validation. The window and the CLI both
/// go through `parse` / `validate` and `ConfigAssignment`, so a value one accepts the other accepts.
///
/// The two lid switches are not here: they have their own commands and the privilege check
/// (`awake on|off [--always]`, the panel switch). Neither is the panel's notification hint.
public enum ConfigKey: String, CaseIterable, Codable, Sendable {
    case endAction
    case grace
    case batteryFloor
    case waitingPatience
    case lidHoldCapHours
    case keepAwakeWhileWorking
    case keepDisplayOn
    case lockOnLidClose
    case countdownSound
    case notifications
    case notifyAllDone
    case notifyWaiting
    case notifyLidReleased
    case notifyEndActionCancelled
    case notificationsHideNames
    case customAgentNames
    case extraClaudeRoots
    case language

    /// The key as typed on the command line: exact, or ignoring case.
    public static func named(_ raw: String) throws -> ConfigKey {
        if let key = ConfigKey(rawValue: raw) { return key }
        if let key = allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) { return key }
        throw ConfigError.unknownKey(raw)
    }

    /// Where the Settings window puts it.
    public var section: ConfigSection {
        switch self {
        case .endAction, .grace: .endAction
        case .batteryFloor, .lidHoldCapHours, .keepAwakeWhileWorking, .keepDisplayOn, .lockOnLidClose: .power
        case .notifications, .notifyAllDone, .notifyWaiting, .notifyLidReleased, .notifyEndActionCancelled,
             .notificationsHideNames: .notifications
        case .waitingPatience, .customAgentNames, .extraClaudeRoots: .agents
        case .countdownSound, .language: .general
        }
    }

    public var kind: ConfigValueKind {
        switch self {
        case .endAction: .choice(EndAction.allCases.map(\.rawValue))
        case .grace: .seconds(Settings.graceRange)
        case .batteryFloor: .integer(Settings.batteryFloorRange)
        case .waitingPatience: .seconds(Settings.waitingPatienceRange)
        case .lidHoldCapHours: .integer(Settings.lidHoldCapHoursRange)
        case .keepAwakeWhileWorking, .keepDisplayOn, .lockOnLidClose, .countdownSound, .notifications,
             .notifyAllDone, .notifyWaiting, .notifyLidReleased, .notifyEndActionCancelled, .notificationsHideNames:
            .bool
        case .customAgentNames: .names(max: Settings.maxCustomAgentNames)
        case .extraClaudeRoots: .folders(max: Settings.maxExtraClaudeRoots)
        case .language: .choice([Self.systemLanguage] + Language.allCases.map(\.rawValue))
        }
    }

    /// `language`'s value for "follow the system".
    public static let systemLanguage = "system"

    public var defaultValue: ConfigValue { value(in: .defaults) }

    /// The label in the Settings window and in `config list`, in the current language.
    public var title: String { L10n.current.configTitle(self) }
    /// One line under the label in the window, in the current language; nil when the label says it all.
    public var help: String? { L10n.current.configHelp(self) }

    public func value(in settings: Settings) -> ConfigValue {
        switch self {
        case .endAction: .text(settings.endAction.rawValue)
        case .grace: .number(settings.grace)
        case .batteryFloor: .number(Double(settings.batteryFloor))
        case .waitingPatience: .number(settings.waitingPatience)
        case .lidHoldCapHours: .number(Double(settings.lidHoldCapHours))
        case .keepAwakeWhileWorking: .bool(settings.keepAwakeWhileWorking)
        case .keepDisplayOn: .bool(settings.keepDisplayOn)
        case .lockOnLidClose: .bool(settings.lockOnLidClose)
        case .countdownSound: .bool(settings.countdownSound)
        case .notifications: .bool(settings.notificationsEnabled)
        case .notifyAllDone: .bool(settings.notifyAllDone)
        case .notifyWaiting: .bool(settings.notifyWaiting)
        case .notifyLidReleased: .bool(settings.notifyLidReleased)
        case .notifyEndActionCancelled: .bool(settings.notifyEndActionCancelled)
        case .notificationsHideNames: .bool(settings.notificationsHideNames)
        case .customAgentNames: .list(settings.customAgentNames)
        case .extraClaudeRoots: .list(settings.extraClaudeRoots)
        case .language: .text(settings.language?.rawValue ?? Self.systemLanguage)
        }
    }

    /// A value typed on the command line: `on|off|true|false|yes|no|1|0` for a switch, a whole
    /// number for a number (seconds for a duration), a listed word for a choice, entries separated
    /// by commas for a list (an empty string clears it). Validated like `validate`.
    public func parse(_ text: String) throws -> ConfigValue {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .bool:
            switch trimmed.lowercased() {
            case "on", "true", "yes", "1": return .bool(true)
            case "off", "false", "no", "0": return .bool(false)
            default: throw ConfigError.expectsOnOff(key: self)
            }
        case .integer, .seconds:
            guard let number = Double(trimmed) else { throw numberError }
            return try validate(.number(number))
        case .choice:
            return try validate(.text(trimmed.lowercased()))
        case .names, .folders:
            let entries = trimmed.isEmpty ? [] : trimmed.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            return try validate(.list(entries))
        }
    }

    /// The value, checked and normalized (numbers made whole, list entries trimmed, trailing
    /// slashes dropped), or the reason it is refused.
    public func validate(_ value: ConfigValue) throws -> ConfigValue {
        switch (kind, value) {
        case (.bool, .bool):
            return value
        case (.integer(let range), .number(let number)):
            guard number.isFinite, number == number.rounded(), range.contains(Int(number)) else { throw numberError }
            return .number(number)
        case (.seconds(let range), .number(let number)):
            guard number.isFinite, number == number.rounded(), range.contains(number) else { throw numberError }
            return .number(number)
        case (.choice(let choices), .text(let text)):
            guard choices.contains(text) else { throw ConfigError.expectsChoice(key: self, choices: choices) }
            return value
        case (.names(let max), .list(let entries)), (.folders(let max), .list(let entries)):
            let cleaned = entries.map(Self.cleaned).filter { !$0.isEmpty }
            if let bad = cleaned.first(where: { !isValidEntry($0) }) {
                throw ConfigError.invalidEntry(key: self, entry: bad)
            }
            let unique = cleaned.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            guard unique.count <= max else { throw ConfigError.tooManyEntries(key: self, max: max) }
            return .list(unique)
        case (.bool, _):
            throw ConfigError.expectsOnOff(key: self)
        case (.integer, _), (.seconds, _):
            throw numberError
        case (.choice(let choices), _):
            throw ConfigError.expectsChoice(key: self, choices: choices)
        case (.names, _), (.folders, _):
            throw ConfigError.invalidEntry(key: self, entry: value.cliText)
        }
    }

    private var numberError: ConfigError {
        switch kind {
        case .integer(let range): .expectsNumber(key: self, min: Double(range.lowerBound), max: Double(range.upperBound))
        case .seconds(let range): .expectsNumber(key: self, min: range.lowerBound, max: range.upperBound)
        default: .expectsNumber(key: self, min: 0, max: 0)
        }
    }

    private static func cleaned(_ entry: String) -> String {
        var text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count > 1, text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// A command name: a letter or digit, then letters, digits and `. _ + -`, at most 64 in all.
    /// A folder: absolute or starting with `~/`, at most 1024 characters, no control character.
    func isValidEntry(_ entry: String) -> Bool {
        switch kind {
        case .names:
            guard (1...64).contains(entry.count), let first = entry.unicodeScalars.first,
                  Self.nameStart.contains(first) else { return false }
            return entry.unicodeScalars.allSatisfy(Self.nameBody.contains)
        case .folders:
            guard entry.count <= 1024, entry.hasPrefix("/") || entry.hasPrefix("~/") else { return false }
            return !entry.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        default:
            return false
        }
    }

    private static let nameStart = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    private static let nameBody = nameStart.union(CharacterSet(charactersIn: "._+-"))

    /// A hand-edited list made valid: entries cleaned, invalid ones and duplicates dropped, cut to
    /// the maximum. Used by `Settings.clamped()`.
    func sanitized(_ entries: [String]) -> [String] {
        let max: Int = switch kind {
        case .names(let max), .folders(let max): max
        default: 0
        }
        let cleaned = entries.map(Self.cleaned).filter { !$0.isEmpty && isValidEntry($0) }
        let unique = cleaned.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return Array(unique.prefix(max))
    }
}

/// The Settings window's sections, in order.
public enum ConfigSection: String, CaseIterable, Sendable {
    case endAction, power, notifications, agents, general

    /// The section name, in the current language (written in capitals; the window shows it in sentence case).
    public var title: String { L10n.current.configSectionTitle(self) }

    public var keys: [ConfigKey] { ConfigKey.allCases.filter { $0.section == self } }
}

/// What a setting holds, and so which control the window draws and what the CLI accepts.
public enum ConfigValueKind: Equatable, Sendable {
    /// A switch.
    case bool
    /// A whole number in the range (percent for the battery floor, hours for the time limit).
    case integer(ClosedRange<Int>)
    /// Whole seconds in the range.
    case seconds(ClosedRange<TimeInterval>)
    /// One of these words.
    case choice([String])
    /// Command names, at most `max`.
    case names(max: Int)
    /// Folder paths, at most `max`.
    case folders(max: Int)

    /// A duration in whole seconds (what `config set` takes; the window shows minutes).
    public var isSeconds: Bool {
        if case .seconds = self { return true }
        return false
    }

    /// Stable word for `config list --json`: "bool", "integer", "seconds", "choice", "list".
    public var code: String {
        switch self {
        case .bool: "bool"
        case .integer: "integer"
        case .seconds: "seconds"
        case .choice: "choice"
        case .names, .folders: "list"
        }
    }
}

/// A setting's value on the wire and in `--json`: a JSON boolean, number, string or array of strings.
public enum ConfigValue: Equatable, Sendable, Codable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case list([String])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let value = try? c.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? c.decode(Double.self) {
            self = .number(value)
        } else if let value = try? c.decode(String.self) {
            self = .text(value)
        } else {
            self = .list(try c.decode([String].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try c.encode(value)
        case .number(let value):
            // Whole numbers as integers, so `--json` prints 120 and not 120.0.
            if value.isFinite, value == value.rounded(), abs(value) < 1e15 { try c.encode(Int64(value)) } else { try c.encode(value) }
        case .text(let value): try c.encode(value)
        case .list(let value): try c.encode(value)
        }
    }

    /// The value as `config set` accepts it back: "on", "120", "sleep", "a,b".
    public var cliText: String {
        switch self {
        case .bool(let value): value ? "on" : "off"
        case .number(let value): value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        case .text(let value): value
        case .list(let value): value.joined(separator: ",")
        }
    }
}

/// Why a setting's name or value is refused, worded by the language (`Localization.configProblem`).
public enum ConfigError: Error, Equatable, Sendable {
    case unknownKey(String)
    case expectsOnOff(key: ConfigKey)
    case expectsNumber(key: ConfigKey, min: Double, max: Double)
    case expectsChoice(key: ConfigKey, choices: [String])
    case tooManyEntries(key: ConfigKey, max: Int)
    case invalidEntry(key: ConfigKey, entry: String)

    public var message: String { L10n.current.configProblem(self) }
}

/// A validated change of one setting: what `lasttrack config set` sends and what the window's
/// controls produce. Decoding validates too, so the app never applies an unchecked value.
public struct ConfigAssignment: Equatable, Sendable, Codable {
    public let key: ConfigKey
    public let value: ConfigValue

    public init(_ key: ConfigKey, _ value: ConfigValue) throws {
        self.key = key
        self.value = try key.validate(value)
    }

    /// `config set <key> <value>` as typed.
    public static func parsing(key: String, value: String) throws -> ConfigAssignment {
        let key = try ConfigKey.named(key)
        return try ConfigAssignment(key, key.parse(value))
    }

    /// The selector next to the end-action switch.
    public static func endAction(_ action: EndAction) -> ConfigAssignment {
        // A listed choice always validates.
        try! ConfigAssignment(.endAction, .text(action.rawValue))
    }

    private enum CodingKeys: String, CodingKey { case key, value }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let key = try c.decode(ConfigKey.self, forKey: .key)
        let value = try c.decode(ConfigValue.self, forKey: .value)
        do {
            try self.init(key, value)
        } catch {
            throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "invalid value for \(key.rawValue)")
        }
    }
}

extension Settings {
    /// These settings with the assignment applied. The value was validated when the assignment
    /// was made, so this cannot fail; `clamped()` is applied all the same.
    public func applying(_ assignment: ConfigAssignment) -> Settings {
        var copy = self
        let value = assignment.value
        func bool() -> Bool { if case .bool(let b) = value { return b } else { return false } }
        func number() -> Double { if case .number(let n) = value { return n } else { return 0 } }
        func text() -> String { if case .text(let t) = value { return t } else { return "" } }
        func list() -> [String] { if case .list(let l) = value { return l } else { return [] } }
        switch assignment.key {
        case .endAction: copy.endAction = EndAction(rawValue: text()) ?? endAction
        case .grace: copy.grace = number()
        case .batteryFloor: copy.batteryFloor = Int(number())
        case .waitingPatience: copy.waitingPatience = number()
        case .lidHoldCapHours: copy.lidHoldCapHours = Int(number())
        case .keepAwakeWhileWorking: copy.keepAwakeWhileWorking = bool()
        case .keepDisplayOn: copy.keepDisplayOn = bool()
        case .lockOnLidClose: copy.lockOnLidClose = bool()
        case .countdownSound: copy.countdownSound = bool()
        case .notifications: copy.notificationsEnabled = bool()
        case .notifyAllDone: copy.notifyAllDone = bool()
        case .notifyWaiting: copy.notifyWaiting = bool()
        case .notifyLidReleased: copy.notifyLidReleased = bool()
        case .notifyEndActionCancelled: copy.notifyEndActionCancelled = bool()
        case .notificationsHideNames: copy.notificationsHideNames = bool()
        case .customAgentNames: copy.customAgentNames = list()
        case .extraClaudeRoots: copy.extraClaudeRoots = list()
        case .language: copy.language = text() == ConfigKey.systemLanguage ? nil : Language(rawValue: text())
        }
        return copy.clamped()
    }
}

/// `lasttrack config list --json` and the reply to the `config` request: every setting in
/// `ConfigKey`, by key. Keys are always present.
///
/// ```
/// {"app":"running","schema":1,"settings":{"batteryFloor":15,"customAgentNames":[],"endAction":"shutdown",...}}
/// ```
/// `config get <key> --json` prints `{"key":"grace","value":120}`.
public struct ConfigReport: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public var schema: Int
    public var app: AppPresence
    public var settings: [String: ConfigValue]

    public init(app: AppPresence, settings: Settings) {
        schema = Self.schemaVersion
        self.app = app
        self.settings = Dictionary(uniqueKeysWithValues: ConfigKey.allCases.map { ($0.rawValue, $0.value(in: settings)) })
    }

    public func value(_ key: ConfigKey) -> ConfigValue? { settings[key.rawValue] }
}

/// `lasttrack config get <key> --json`.
public struct ConfigEntry: Codable, Equatable, Sendable {
    public var key: ConfigKey
    public var value: ConfigValue

    public init(key: ConfigKey, value: ConfigValue) {
        self.key = key
        self.value = value
    }
}
