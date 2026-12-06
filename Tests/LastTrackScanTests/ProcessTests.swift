import AgentWakeCore
@testable import AgentWakeScan
import Darwin
import Foundation
import Testing

@Suite struct SystemProcessInspectorTests {
    let inspector = SystemProcessInspector()

    @Test func ownProcessIsAliveAndListed() throws {
        #expect(inspector.isAlive(pid: getpid()))
        let processes = inspector.listProcesses(argumentsUnder: [getpid()])
        let me = try #require(processes.first { $0.pid == getpid() })
        #expect(me.parentPID == getppid())
        #expect(!me.commandLine.isEmpty)
        #expect(processes.contains { $0.pid == getppid() })
    }

    /// argv is read only where the shell count needs it: a tick used to read it for every process
    /// of the user (about 500 sysctls), which was most of the app's idle CPU.
    @Test func argumentsAreReadOnlyUnderTheRoots() throws {
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        let pid = child.processIdentifier
        defer {
            child.terminate()
            child.waitUntilExit()
        }
        let under = try #require(inspector.listProcesses(argumentsUnder: [getpid()]).first { $0.pid == pid })
        #expect(under.parentPID == getpid())
        #expect(under.commandLine == "/bin/sleep 30")

        let outside = try #require(inspector.listProcesses(argumentsUnder: []).first { $0.pid == pid })
        #expect(outside.parentPID == getpid())
        #expect(outside.commandLine == "sleep")
        let parent = try #require(inspector.listProcesses(argumentsUnder: [pid]).first { $0.pid == getpid() })
        #expect(!parent.commandLine.contains(" "), "a process above the root keeps its short name")
    }

    @Test func impossiblePidsAreNotAlive() {
        #expect(!inspector.isAlive(pid: 0))
        #expect(!inspector.isAlive(pid: -1))
        #expect(!inspector.isAlive(pid: Int32.max))
        #expect(!inspector.isClaude(pid: Int32.max, procStart: nil))
    }

    @Test func aStoppedChildReadsAsStoppedUntilItIsContinued() throws {
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        let pid = child.processIdentifier
        defer {
            kill(pid, SIGCONT)
            child.terminate()
            child.waitUntilExit()
        }
        #expect(!inspector.isStopped(pid: pid))
        #expect(kill(pid, SIGSTOP) == 0)
        for _ in 0..<100 where !inspector.isStopped(pid: pid) { usleep(10_000) }
        #expect(inspector.isStopped(pid: pid))
        #expect(kill(pid, SIGCONT) == 0)
        for _ in 0..<100 where inspector.isStopped(pid: pid) { usleep(10_000) }
        #expect(!inspector.isStopped(pid: pid))
        #expect(!inspector.isStopped(pid: Int32.max))
    }

    @Test func testRunnerIsNotClaude() {
        #expect(!inspector.isClaude(pid: getpid(), procStart: nil))
    }

    @Test func claudeBinaryRecognition() {
        #expect(SystemProcessInspector.looksLikeClaude(name: "claude", executablePath: nil) { nil })
        #expect(SystemProcessInspector.looksLikeClaude(
            name: "2.1.337", executablePath: "/Users/u/.local/share/claude/versions/2.1.337") { nil })
        #expect(SystemProcessInspector.looksLikeClaude(
            name: "claude", executablePath: "/Users/u/Library/Application Support/Claude/claude-code/2.1.335/claude") { nil })
        #expect(SystemProcessInspector.looksLikeClaude(name: "node", executablePath: "/opt/homebrew/bin/node") {
            ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]
        })
        #expect(!SystemProcessInspector.looksLikeClaude(name: "Claude Helper", executablePath:
            "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper") { ["Claude Helper"] })
        #expect(!SystemProcessInspector.looksLikeClaude(name: "zsh", executablePath: "/bin/zsh") {
            ["/bin/zsh", "-c", "source /Users/u/.claude/shell-snapshots/snapshot.sh && claude --version"]
        })
    }

    @Test func procStartIsCompared() {
        // Claude Code writes `ps -o lstart=` output in UTC and the C locale.
        let start = Date.iso("2026-12-05T21:27:41Z").addingTimeInterval(0.6)
        #expect(SystemProcessInspector.startTimeMatches(procStart: "Sat Dec  5 21:27:41 2026", start: start) == true)
        #expect(SystemProcessInspector.startTimeMatches(procStart: " Sat Dec 5 21:27:41 2026 ", start: start) == true)
        #expect(SystemProcessInspector.startTimeMatches(procStart: "Fri Dec  4 21:27:41 2026", start: start) == false)
        #expect(SystemProcessInspector.startTimeMatches(procStart: "Sat Dec  5 21:29:41 2026", start: start) == false)
        #expect(SystemProcessInspector.startTimeMatches(procStart: "sam.  5 déc. 22:27:41 2026", start: start) == nil)
        #expect(SystemProcessInspector.startTimeMatches(procStart: "", start: start) == nil)
    }
}

@Suite struct ShellCounterTests {
    @Test func countsTopmostShellsUnderSessions() {
        let counts = ShellCounter.count(FixtureProcesses.busyNight.processes, sessionPIDs: [101, 808])
        #expect(counts == [101: 1, 808: 1])
    }

    @Test func deepChainsAndCyclesTerminate() {
        var table = (2..<200).map { ProcessEntry(pid: Int32($0), parentPID: Int32($0 - 1), commandLine: "x") }
        table.append(ProcessEntry(pid: 500, parentPID: 199, commandLine: "zsh -c source /h/.claude/shell-snapshots/s.sh"))
        table.append(ProcessEntry(pid: 600, parentPID: 601, commandLine: "zsh /h/.claude/shell-snapshots/s.sh"))
        table.append(ProcessEntry(pid: 601, parentPID: 600, commandLine: "y"))
        // Session 2 is more than 64 ancestors away from 500: not counted, and nothing hangs.
        #expect(ShellCounter.count(table, sessionPIDs: [2, 700]).isEmpty)
        #expect(ShellCounter.count(table, sessionPIDs: [190]) == [190: 1])
    }

    @Test func customClaudeFolderMarker() {
        let table = [
            ProcessEntry(pid: 10, parentPID: 1, commandLine: "claude"),
            ProcessEntry(pid: 11, parentPID: 10, commandLine: "zsh -c source /h/cfg/claude-alt/shell-snapshots/s.sh"),
        ]
        #expect(ShellCounter.count(table, sessionPIDs: [10]).isEmpty)
        let markers = ShellCounter.markers(claudeDirectory: "/h/cfg/claude-alt")
        #expect(ShellCounter.count(table, sessionPIDs: [10], markers: markers) == [10: 1])
        #expect(ShellCounter.markers(claudeDirectory: "/Users/u/.claude") == [ShellCounter.marker])
    }
}

@Test func aMatchingStartTimeIsBelievedOverTheBinaryHeuristic() {
    #expect(SystemProcessInspector.decide(startMatch: true, looksLikeClaude: false), "a new install path")
    #expect(!SystemProcessInspector.decide(startMatch: false, looksLikeClaude: true), "a reused pid")
    #expect(!SystemProcessInspector.decide(startMatch: nil, looksLikeClaude: false), "a stale file, another program")
    #expect(SystemProcessInspector.decide(startMatch: nil, looksLikeClaude: true))
}
