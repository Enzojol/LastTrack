import LastTrackCore
import Foundation

/// What the user asked `lasttrack` to do.
public enum CLICommand: Equatable, Sendable {
    case help
    case version
    case status(json: Bool)
    case agents(json: Bool)
    case awake(on: Bool, always: Bool, json: Bool)
    /// `awake idle on|off`: idle-sleep prevention while agents work.
    case awakeIdle(on: Bool, json: Bool)
    /// `action` nil: the setting's action.
    case shutdownArm(grace: TimeInterval?, action: EndAction? = nil, json: Bool)
    case shutdownDisarm(json: Bool)
    case shutdownCancel(json: Bool)
    /// `hold on`, `hold for <duration>`, `hold until <HH:MM>`.
    case hold(HoldRequest, json: Bool)
    /// `hold off`.
    case holdOff(json: Bool)
    case configList(json: Bool)
    case configGet(ConfigKey, json: Bool)
    /// Validated at parse time by `ConfigKey`, as the Settings window does.
    case configSet(ConfigAssignment, json: Bool)
    case wait(timeout: TimeInterval?)
    case doctor(json: Bool)
}

/// What `hold` asked for, before it is resolved against the clock (`clock` needs today's date
/// and time zone, which the runner has and the parser does not).
public enum HoldRequest: Equatable, Sendable {
    case untilTurnedOff
    case duration(TimeInterval)
    case clock(hour: Int, minute: Int)

    /// The span to send, or nil when a clock time cannot be resolved.
    public func span(now: Date, calendar: Calendar = .current) -> ManualHoldSpan? {
        switch self {
        case .untilTurnedOff: .untilTurnedOff
        case .duration(let seconds): .duration(seconds)
        case .clock(let hour, let minute):
            ManualHoldSpan.nextOccurrence(hour: hour, minute: minute, after: now, calendar: calendar).map { .until($0) }
        }
    }
}

/// A usage mistake, reported with exit code 2. The message is worded in the current language.
public struct CLIUsageError: Error, Equatable, Sendable {
    public var problem: UsageProblem
    public init(_ problem: UsageProblem) { self.problem = problem }
    public var message: String { L10n.current.usageProblem(problem) }
}

public enum CLIParser {
    public static func parse(_ arguments: [String]) throws -> CLICommand {
        guard let name = arguments.first else { throw CLIUsageError(.noCommand) }
        var reader = ArgumentReader(Array(arguments.dropFirst()))

        switch name {
        case "--help", "-h", "help":
            return .help
        case "--version", "-V", "version":
            return .version
        default:
            break
        }
        // `lasttrack <command> --help` shows the same full help.
        if reader.flag("--help") || reader.flag("-h") { return .help }

        switch name {
        case "status":
            let json = reader.flag("--json")
            try reader.finish(positionals: 0, for: name)
            return .status(json: json)

        case "agents":
            let json = reader.flag("--json")
            try reader.finish(positionals: 0, for: name)
            return .agents(json: json)

        case "awake":
            let json = reader.flag("--json")
            let always = reader.flag("--always")
            let positionals = try reader.finish(positionals: 1...2, for: name)
            if positionals[0] == "idle" {
                if always { throw CLIUsageError(.alwaysWithIdle) }
                guard positionals.count == 2 else { throw CLIUsageError(.idleExpectsOnOff(got: nil)) }
                switch positionals[1] {
                case "on": return .awakeIdle(on: true, json: json)
                case "off": return .awakeIdle(on: false, json: json)
                default: throw CLIUsageError(.idleExpectsOnOff(got: positionals[1]))
                }
            }
            guard positionals.count == 1 else {
                throw CLIUsageError(.extraArguments(command: name, extra: positionals.dropFirst().joined(separator: " ")))
            }
            switch positionals[0] {
            case "on": return .awake(on: true, always: always, json: json)
            case "off":
                if always { throw CLIUsageError(.alwaysOnlyWithOn) }
                return .awake(on: false, always: false, json: json)
            default: throw CLIUsageError(.awakeExpectsOnOff(got: positionals[0]))
            }

        case "shutdown":
            let json = reader.flag("--json")
            let grace = try reader.value("--grace")
            let action = try reader.value("--action")
            let positionals = try reader.finish(positionals: 1, for: name)
            switch positionals[0] {
            case "arm":
                return .shutdownArm(grace: try grace.map(parseGrace), action: try action.map(parseAction), json: json)
            case "disarm", "cancel":
                if grace != nil { throw CLIUsageError(.graceOnlyWithArm) }
                if action != nil { throw CLIUsageError(.actionOnlyWithArm) }
                return positionals[0] == "disarm" ? .shutdownDisarm(json: json) : .shutdownCancel(json: json)
            default:
                throw CLIUsageError(.shutdownExpectsAction(got: positionals[0]))
            }

        case "hold":
            let json = reader.flag("--json")
            let positionals = try reader.finish(positionals: 0...2, for: name)
            guard let verb = positionals.first else { throw CLIUsageError(.holdExpects(got: nil)) }
            switch (verb, positionals.count) {
            case ("on", 1): return .hold(.untilTurnedOff, json: json)
            case ("off", 1): return .holdOff(json: json)
            case ("for", 2): return .hold(.duration(try parseHoldDuration(positionals[1])), json: json)
            case ("until", 2):
                let (hour, minute) = try parseClock(positionals[1])
                return .hold(.clock(hour: hour, minute: minute), json: json)
            case ("for", 1), ("until", 1): throw CLIUsageError(.missingArgument(command: "\(name) \(verb)"))
            case ("on", _), ("off", _):
                throw CLIUsageError(.extraArguments(command: "\(name) \(verb)", extra: positionals.dropFirst().joined(separator: " ")))
            default: throw CLIUsageError(.holdExpects(got: verb))
            }

        case "config":
            let json = reader.flag("--json")
            let positionals = try reader.finish(positionals: 0...3, for: name)
            guard let verb = positionals.first else { throw CLIUsageError(.configExpects(got: nil)) }
            do {
                switch (verb, positionals.count) {
                case ("list", 1): return .configList(json: json)
                case ("get", 2): return .configGet(try ConfigKey.named(positionals[1]), json: json)
                case ("set", 3): return .configSet(try ConfigAssignment.parsing(key: positionals[1], value: positionals[2]), json: json)
                case ("get", 1), ("set", 1), ("set", 2): throw CLIUsageError(.missingArgument(command: "\(name) \(verb)"))
                case ("list", _), ("get", _), ("set", _):
                    let used = verb == "list" ? 1 : verb == "get" ? 2 : 3
                    throw CLIUsageError(.extraArguments(command: "\(name) \(verb)", extra: positionals.dropFirst(used).joined(separator: " ")))
                default: throw CLIUsageError(.configExpects(got: verb))
                }
            } catch let error as ConfigError {
                throw CLIUsageError(.config(error))
            }

        case "wait":
            let timeout = try reader.value("--timeout")
            try reader.finish(positionals: 0, for: name)
            return .wait(timeout: try timeout.map(parseTimeout))

        case "doctor":
            let json = reader.flag("--json")
            try reader.finish(positionals: 0, for: name)
            return .doctor(json: json)

        default:
            throw CLIUsageError(.unknownCommand(name))
        }
    }

    private static func parseGrace(_ raw: String) throws -> TimeInterval {
        let range = Settings.graceRange
        guard let seconds = TimeInterval(raw), seconds.isFinite, range.contains(seconds) else {
            throw CLIUsageError(.graceRange(min: Int(range.lowerBound), max: Int(range.upperBound)))
        }
        return seconds
    }

    private static func parseAction(_ raw: String) throws -> EndAction {
        guard let action = EndAction(rawValue: raw.lowercased()) else { throw CLIUsageError(.actionExpects(got: raw)) }
        return action
    }

    /// `30m`, `2h`, `1h30m`, `1h30`: one minute to 24 hours (`ManualHoldSpan.durationRange`).
    static func parseHoldDuration(_ raw: String) throws -> TimeInterval {
        let text = raw.lowercased()
        var hours = 0, minutes = 0, number = "", sawUnit = false, sawHours = false, sawMinutes = false
        for character in text {
            if character.isASCII, character.isNumber {
                number.append(character)
            } else if character == "h", !number.isEmpty, !sawHours, !sawMinutes {
                hours = Int(number) ?? -1
                number = ""
                sawHours = true
                sawUnit = true
            } else if character == "m", !number.isEmpty, !sawMinutes {
                minutes = Int(number) ?? -1
                number = ""
                sawMinutes = true
                sawUnit = true
            } else {
                throw CLIUsageError(.holdDuration(got: raw))
            }
        }
        if !number.isEmpty {
            // Trailing digits are minutes after hours ("1h30"); a bare number has no unit.
            guard sawHours, !sawMinutes, let trailing = Int(number) else { throw CLIUsageError(.holdDuration(got: raw)) }
            minutes = trailing
        }
        let seconds = TimeInterval(hours * 3600 + minutes * 60)
        guard sawUnit, hours >= 0, minutes >= 0, ManualHoldSpan.durationRange.contains(seconds) else {
            throw CLIUsageError(.holdDuration(got: raw))
        }
        return seconds
    }

    /// `23:30`, `7:05`: a time on the 24-hour clock.
    static func parseClock(_ raw: String) throws -> (Int, Int) {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute)
        else { throw CLIUsageError(.holdClock(got: raw)) }
        return (hour, minute)
    }

    private static func parseTimeout(_ raw: String) throws -> TimeInterval {
        guard let seconds = TimeInterval(raw), seconds.isFinite, seconds >= 0 else {
            throw CLIUsageError(.timeoutNotPositive)
        }
        return seconds
    }
}

/// Consumes flags and values out of the arguments after the command name.
private struct ArgumentReader {
    private var tokens: [String]

    init(_ tokens: [String]) { self.tokens = tokens }

    /// True when the flag was present (once or more); removes it.
    mutating func flag(_ name: String) -> Bool {
        let before = tokens.count
        tokens.removeAll { $0 == name }
        return tokens.count != before
    }

    /// `--name value` or `--name=value`. Nil when absent.
    mutating func value(_ name: String) throws -> String? {
        var found: String?
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token == name {
                guard index + 1 < tokens.count, !tokens[index + 1].hasPrefix("--") else {
                    throw CLIUsageError(.missingValue(option: name))
                }
                found = tokens[index + 1]
                tokens.removeSubrange(index...(index + 1))
            } else if token.hasPrefix(name + "=") {
                found = String(token.dropFirst(name.count + 1))
                tokens.remove(at: index)
            } else {
                index += 1
            }
        }
        return found
    }

    /// What is left must be exactly `positionals` plain words.
    @discardableResult
    mutating func finish(positionals count: Int, for command: String) throws -> [String] {
        try finish(positionals: count...count, for: command)
    }

    /// What is left must be plain words, as many as `range` allows.
    @discardableResult
    mutating func finish(positionals range: ClosedRange<Int>, for command: String) throws -> [String] {
        if let option = tokens.first(where: { $0.hasPrefix("-") && $0 != "-" }) {
            throw CLIUsageError(.unknownOption(command: command, option: option))
        }
        guard range.contains(tokens.count) else {
            throw CLIUsageError(
                tokens.count < range.lowerBound
                    ? .missingArgument(command: command)
                    : .extraArguments(command: command, extra: tokens.dropFirst(range.upperBound).joined(separator: " ")))
        }
        return tokens
    }
}
