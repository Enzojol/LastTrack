@testable import LastTrackControl
import LastTrackCore
import Foundation
import Testing

@Suite struct CLIParserTests {
    @Test(arguments: [
        (["status"], CLICommand.status(json: false)),
        (["status", "--json"], .status(json: true)),
        (["agents", "--json"], .agents(json: true)),
        (["agents"], .agents(json: false)),
        (["awake", "on"], .awake(on: true, always: false, json: false)),
        (["awake", "on", "--always"], .awake(on: true, always: true, json: false)),
        (["awake", "--always", "on"], .awake(on: true, always: true, json: false)),
        (["awake", "off"], .awake(on: false, always: false, json: false)),
        (["awake", "off", "--json"], .awake(on: false, always: false, json: true)),
        (["awake", "idle", "off"], .awakeIdle(on: false, json: false)),
        (["awake", "idle", "on", "--json"], .awakeIdle(on: true, json: true)),
        (["shutdown", "arm"], .shutdownArm(grace: nil, json: false)),
        (["shutdown", "arm", "--grace", "300"], .shutdownArm(grace: 300, json: false)),
        (["shutdown", "arm", "--grace=0"], .shutdownArm(grace: 0, json: false)),
        (["shutdown", "--grace", "45", "arm", "--json"], .shutdownArm(grace: 45, json: true)),
        (["shutdown", "disarm"], .shutdownDisarm(json: false)),
        (["shutdown", "cancel", "--json"], .shutdownCancel(json: true)),
        (["wait"], .wait(timeout: nil)),
        (["wait", "--timeout", "90"], .wait(timeout: 90)),
        (["wait", "--timeout=1.5"], .wait(timeout: 1.5)),
        (["doctor"], .doctor(json: false)),
        (["doctor", "--json"], .doctor(json: true)),
        (["--version"], .version),
        (["version"], .version),
        (["--help"], .help),
        (["-h"], .help),
        (["status", "--help"], .help),
        (["shutdown", "arm", "--help"], .help),
    ])
    func parses(arguments: [String], expected: CLICommand) throws {
        #expect(try CLIParser.parse(arguments) == expected)
    }

    @Test(arguments: [
        [],
        ["frobnicate"],
        ["status", "extra"],
        ["status", "--verbose"],
        ["awake"],
        ["awake", "maybe"],
        ["awake", "on", "off"],
        ["awake", "off", "--always"],
        ["awake", "idle"],
        ["awake", "idle", "maybe"],
        ["awake", "idle", "on", "--always"],
        ["awake", "idle", "on", "off"],
        ["awake", "on", "idle"],
        ["shutdown"],
        ["shutdown", "now"],
        ["shutdown", "arm", "--grace"],
        ["shutdown", "arm", "--grace", "abc"],
        ["shutdown", "arm", "--grace", "-5"],
        ["shutdown", "arm", "--grace", "7200"],
        ["shutdown", "arm", "--grace", "nan"],
        ["shutdown", "disarm", "--grace", "30"],
        ["wait", "--timeout", "-1"],
        ["wait", "--timeout", "soon"],
        ["wait", "now"],
        ["doctor", "--fix"],
    ])
    func rejects(arguments: [String]) {
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(arguments) }
    }
}

/// The grammar of features F1, F2 and F11, frozen before the commands do anything.
@Suite struct NewCommandGrammar {
    @Test(arguments: [
        (["shutdown", "arm", "--action", "sleep"], CLICommand.shutdownArm(grace: nil, action: .sleep, json: false)),
        (["shutdown", "arm", "--action=shutdown", "--grace", "30"], .shutdownArm(grace: 30, action: .shutdown, json: false)),
        (["shutdown", "arm", "--action", "SLEEP", "--json"], .shutdownArm(grace: nil, action: .sleep, json: true)),
        (["hold", "on"], .hold(.untilTurnedOff, json: false)),
        (["hold", "off", "--json"], .holdOff(json: true)),
        (["hold", "for", "2h"], .hold(.duration(7200), json: false)),
        (["hold", "for", "90m"], .hold(.duration(5400), json: false)),
        (["hold", "for", "1h30m"], .hold(.duration(5400), json: false)),
        (["hold", "for", "1h30"], .hold(.duration(5400), json: false)),
        (["hold", "for", "24h"], .hold(.duration(86400), json: false)),
        (["hold", "for", "1m"], .hold(.duration(60), json: false)),
        (["hold", "until", "23:30"], .hold(.clock(hour: 23, minute: 30), json: false)),
        (["hold", "until", "7:05", "--json"], .hold(.clock(hour: 7, minute: 5), json: true)),
        (["config", "list"], .configList(json: false)),
        (["config", "list", "--json"], .configList(json: true)),
        (["config", "get", "grace"], .configGet(.grace, json: false)),
        (["config", "get", "endaction", "--json"], .configGet(.endAction, json: true)),
    ])
    func parses(arguments: [String], expected: CLICommand) throws {
        #expect(try CLIParser.parse(arguments) == expected)
    }

    @Test func configSetIsValidatedAtParseTime() throws {
        #expect(try CLIParser.parse(["config", "set", "endAction", "sleep"])
            == .configSet(try ConfigAssignment(.endAction, .text("sleep")), json: false))
        #expect(try CLIParser.parse(["config", "set", "lidHoldCapHours", "0", "--json"])
            == .configSet(try ConfigAssignment(.lidHoldCapHours, .number(0)), json: true))
        #expect(throws: CLIUsageError(.config(.expectsNumber(key: .grace, min: 0, max: 3600)))) {
            try CLIParser.parse(["config", "set", "grace", "9999"])
        }
        #expect(throws: CLIUsageError(.config(.expectsNumber(key: .batteryFloor, min: 5, max: 95)))) {
            try CLIParser.parse(["config", "set", "batteryFloor", "0"])
        }
        #expect(try CLIParser.parse(["config", "set", "batteryFloor", "5"])
            == .configSet(try ConfigAssignment(.batteryFloor, .number(5)), json: false))
        #expect(throws: CLIUsageError(.config(.unknownKey("lidAwake")))) {
            try CLIParser.parse(["config", "set", "lidAwake", "on"])
        }
    }

    @Test(arguments: [
        ["shutdown", "arm", "--action"],
        ["shutdown", "arm", "--action", "reboot"],
        ["shutdown", "disarm", "--action", "sleep"],
        ["shutdown", "cancel", "--action", "sleep"],
        ["hold"],
        ["hold", "maybe"],
        ["hold", "on", "now"],
        ["hold", "for"],
        ["hold", "for", "2"],
        ["hold", "for", "30s"],
        ["hold", "for", "25h"],
        ["hold", "for", "0m"],
        ["hold", "for", "h"],
        ["hold", "for", "1m30h"],
        ["hold", "until"],
        ["hold", "until", "24:00"],
        ["hold", "until", "23:60"],
        ["hold", "until", "2330"],
        ["hold", "until", "noon"],
        ["config"],
        ["config", "show"],
        ["config", "get"],
        ["config", "get", "nope"],
        ["config", "set", "grace"],
        ["config", "list", "extra"],
        ["config", "set", "keepDisplayOn", "maybe"],
    ])
    func rejects(arguments: [String]) {
        #expect(throws: CLIUsageError.self) { try CLIParser.parse(arguments) }
    }

    @Test func aClockTimeResolvesToTheNextOccurrence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_796_524_340) // 02:32:20 UTC
        #expect(HoldRequest.clock(hour: 3, minute: 0).span(now: now, calendar: calendar) == .until(now + 1660))
        #expect(HoldRequest.duration(60).span(now: now) == .duration(60))
        #expect(HoldRequest.untilTurnedOff.span(now: now) == .untilTurnedOff)
    }
}
