import LastTrackCore
@testable import LastTrackScan
import Foundation
import Testing

// MARK: Script forms

@Test func agentToolsAreFoundUnderTheirScriptHosts() {
    let names = ProcessOnlyAgents.names(ScanSettings()) + ProcessAgentWatcher.fallbackNames
    #expect(ScriptForms.tool(arguments: ["node", "/opt/homebrew/bin/gemini", "--yolo"], names: names) == "gemini")
    #expect(ScriptForms.tool(
        arguments: ["node", "--no-warnings", "/usr/local/lib/node_modules/@google/gemini-cli/dist/index.js"], names: names) == "gemini")
    #expect(ScriptForms.tool(arguments: ["node", "/x/node_modules/@github/copilot/index.js"], names: names) == "copilot")
    #expect(ScriptForms.tool(arguments: ["node", "/x/node_modules/@openai/codex/bin/codex.js"], names: names) == "codex")
    #expect(ScriptForms.tool(arguments: ["bun", "/x/node_modules/opencode-ai/bin/opencode"], names: names) == "opencode")
    #expect(ScriptForms.tool(arguments: ["/usr/bin/python3.12", "/home/bin/aider", "--model", "x"], names: names) == "aider")
    #expect(ScriptForms.tool(arguments: ["python3", "-m", "aider.main"], names: names) == "aider")
    #expect(ScriptForms.tool(arguments: ["python3", "-m", "http.server"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["node", "/x/node_modules/typescript/bin/tsc"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["node"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["node", "/x/gemini.js"], names: ["aider"]) == nil, "only the watched names")
    #expect(ScriptForms.tool(arguments: ["python3", "-m", "aider"], names: names) == "aider")
    #expect(ScriptForms.tool(arguments: ["node", "/x/node_modules/some-tool/bin/gemini.js"], names: names) == "gemini")
    #expect(ScriptForms.tool(arguments: ["python3", "/venv/lib/python3.12/site-packages/aider/aider.py"], names: names) == "aider")
    #expect(ScriptForms.tool(arguments: ["/usr/bin/python3", "/Users/x/.local/pipx/venvs/aider-chat/bin/aider"], names: names) == "aider")
}

@Test func ordinaryScriptsNamedLikeAToolAreNotAgents() {
    let names = ProcessOnlyAgents.builtInNames + ["claude", "codex"]
    #expect(ScriptForms.tool(arguments: ["python3", "/Users/x/scripts/claude.py"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["python3", "gemini.py", "--batch"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["node", "amp.js"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["python3", "-m", "copilot.server"], names: names) == nil)
    #expect(ScriptForms.tool(arguments: ["node", "/Users/x/tools/gemini"], names: names) == nil, "an extensionless script outside bin")
}

@Test func scriptHostsAreRecognizedByName() {
    for host in ["node", "bun", "deno", "python", "python3", "python3.12", "Python"] {
        #expect(ScriptForms.isHost(host), "\(host)")
    }
    for other in ["zsh", "nodemon", "python3.", "python3.x", "codex", ""] {
        #expect(!ScriptForms.isHost(other), "\(other)")
    }
}

@Test func namesMatchExactlyOrOnTheKernelsSixteenCharacters() {
    let names = ["gemini", "my-very-long-agent-name", "my-very-long-age"]
    #expect(ScriptForms.matchName("gemini", names: names) == "gemini")
    #expect(ScriptForms.matchName("Gemini", names: names) == nil)
    #expect(ScriptForms.matchName("my-very-long-age", names: names) == "my-very-long-age", "an exact name wins")
    #expect(ScriptForms.matchName("my-very-long-age", names: ["my-very-long-agent-name"]) == "my-very-long-agent-name")
    #expect(ScriptForms.matchName("", names: names) == nil)
    #expect(ScriptForms.matchName("Claude", names: ["claude"]) == nil, "the desktop app is not the command-line tool")
}

// MARK: The watcher

@Suite struct ProcessAgentWatcherTests {
    static let started = FixtureHome.now.addingTimeInterval(-900)

    let processes = ProviderProcesses(FakeProcessInspector(
        alive: [10, 20, 21, 22, 30, 40],
        processes: [
            ProcessEntry(pid: 10, parentPID: 1, commandLine: "zsh"),
            ProcessEntry(pid: 20, parentPID: 10, commandLine: "node"),  // gemini's launcher
            ProcessEntry(pid: 21, parentPID: 20, commandLine: "node"),  // gemini's worker, same script
            ProcessEntry(pid: 22, parentPID: 21, commandLine: "rg"),
            ProcessEntry(pid: 30, parentPID: 10, commandLine: "aider"),
            ProcessEntry(pid: 40, parentPID: 10, commandLine: "node"),  // something else
        ],
        cpu: [20: 5, 21: 50, 22: 1, 30: 2],
        argv: [20: ["node", "/opt/bin/gemini"], 21: ["node", "/opt/bin/gemini", "--worker"], 40: ["node", "/srv/app.js"]],
        startTimes: [20: started, 30: started.addingTimeInterval(60)],
        workingDirectories: [20: "/w/gem", 30: "/w/aid"]))

    func watcher(quietAfter: TimeInterval = 600) -> ProcessAgentWatcher {
        ProcessAgentWatcher(table: ProcessTableSource(processes: processes), quietAfter: quietAfter)
    }

    func scan(
        _ watcher: ProcessAgentWatcher, at now: Date = FixtureHome.now, settings: ScanSettings = ScanSettings(),
        claimed: Set<Int32> = []
    ) -> AgentProviderResult {
        watcher.scan(AgentScanContext(now: now, settings: settings, claimedPIDs: claimed))
    }

    @Test func eachToolIsOneRowWithItsNameStartAndFolder() throws {
        let result = scan(watcher())
        #expect(result.sessions.map(\.pid) == [20, 30], "the worker under the launcher is folded")
        let gemini = try #require(result.sessions.first)
        #expect(gemini.id == "process-20" && gemini.name == "gemini" && gemini.cwd == "/w/gem")
        #expect(gemini.since == Self.started)
        #expect(gemini.kind == .other && gemini.source == .process && gemini.profile == nil)
        #expect(gemini.status == .busy, "a process seen for the first time is active")
        #expect(result.claimedPIDs == [20, 21, 22, 30])
        #expect(!result.failed && result.uncertainCount == 0)
    }

    @Test func argvIsReadOncePerScriptHost() {
        let watcher = watcher()
        _ = scan(watcher)
        _ = scan(watcher, at: FixtureHome.now.addingTimeInterval(2))
        #expect(processes.argumentReads.sorted() == [20, 21, 40])
    }

    @Test func aQuietToolIsIdleAfterTheQuietAgeAndBusyWhenItWorksAgain() throws {
        let watcher = watcher()
        _ = scan(watcher)
        let quiet = scan(watcher, at: FixtureHome.now.addingTimeInterval(601))
        #expect(quiet.sessions.allSatisfy { $0.status == .idle && !$0.isWorking && !$0.isUncertain })
        #expect(quiet.sessions.count == 2, "still listed, holding nothing")

        processes.update { $0.cpu[22] = 4 }  // gemini's child ran a search
        let again = scan(watcher, at: FixtureHome.now.addingTimeInterval(603))
        #expect(try #require(again.sessions.first { $0.pid == 20 }).status == .busy)
        #expect(try #require(again.sessions.first { $0.pid == 30 }).status == .idle)
    }

    @Test func aCPUThatCannotBeReadIsUncertain() throws {
        processes.update { $0.cpu = [:] }
        let session = try #require(scan(watcher()).sessions.first)
        #expect(session.status == .unknown && session.isUncertain)
    }

    @Test func claimedProcessesAndEverythingBelowThemAreSkipped() {
        let result = scan(watcher(), claimed: [10])
        #expect(result.sessions.isEmpty, "a Claude session's Bash tool ran them")
        #expect(result.claimedPIDs.isEmpty)
    }

    @Test func customNamesAreWatchedToo() throws {
        processes.update {
            $0.alive.insert(50)
            $0.processes.append(ProcessEntry(pid: 50, parentPID: 1, commandLine: "my-agent"))
            $0.cpu[50] = 1
        }
        #expect(!scan(watcher()).sessions.contains { $0.pid == 50 })
        let session = try #require(scan(watcher(), settings: ScanSettings(customAgentNames: ["my-agent"])).sessions.first { $0.pid == 50 })
        #expect(session.name == "my-agent" && session.since == FixtureHome.now, "no start time: first seen")
    }

    @Test func aClaudeWithoutSessionFileAndALeftoverCodexAreRows() throws {
        processes.set(FakeProcessInspector(
            alive: [60, 61, 62],
            processes: [
                ProcessEntry(pid: 60, parentPID: 1, commandLine: "claude"),
                ProcessEntry(pid: 61, parentPID: 1, commandLine: "codex"),
                ProcessEntry(pid: 62, parentPID: 1, commandLine: "Claude"),
            ],
            cpu: [60: 1, 61: 1, 62: 1]))
        let rows = scan(watcher()).sessions
        #expect(rows.map(\.pid) == [60, 61])
        #expect(rows.map(\.kind) == [.claudeCode, .codex])
        #expect(rows.map(\.name) == ["claude", "codex"])
    }

    @Test func aGoneProcessLeavesNoRow() {
        let watcher = watcher()
        _ = scan(watcher)
        processes.update { $0.processes.removeAll { $0.pid == 30 } }
        #expect(scan(watcher, at: FixtureHome.now.addingTimeInterval(2)).sessions.map(\.pid) == [20])
    }

    @Test func anEmptyProcessTableIsBlind() {
        processes.set(FakeProcessInspector())
        let result = scan(watcher())
        #expect(result.failed && result.sessions.isEmpty)
    }
}
