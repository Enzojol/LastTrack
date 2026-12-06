@testable import LastTrackControl
import LastTrackCore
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
