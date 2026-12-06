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
    case shutdownArm(grace: TimeInterval?, json: Bool)
    case shutdownDisarm(json: Bool)
    case shutdownCancel(json: Bool)
    case wait(timeout: TimeInterval?)
    case doctor(json: Bool)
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
            let positionals = try reader.finish(positionals: 1, for: name)
            switch positionals[0] {
            case "arm":
                return .shutdownArm(grace: try grace.map(parseGrace), json: json)
            case "disarm", "cancel":
                if grace != nil { throw CLIUsageError(.graceOnlyWithArm) }
                return positionals[0] == "disarm" ? .shutdownDisarm(json: json) : .shutdownCancel(json: json)
            default:
                throw CLIUsageError(.shutdownExpectsAction(got: positionals[0]))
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
