import AgentWakeCore
import AgentWakePower
import Darwin
import Foundation
import Testing

/// The real script, run with sudo swapped for printf so it can never touch power settings.
@Suite struct WatchdogTests {
    private func defanged() throws -> String {
        let script = PowerCommands.watchdogScript
        try #require(script.contains("/usr/bin/sudo -n /usr/bin/pmset"))
        return script.replacingOccurrences(of: "/usr/bin/sudo", with: "/usr/bin/printf '%s '")
    }

    private func deadPID() throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        return process.processIdentifier
    }

    @Test func appGoneAndFlagPresentResetsThenClearsTheFlag() throws {
        let paths = try temporaryPaths()
        try FileManager.default.createDirectory(at: paths.applicationSupport, withIntermediateDirectories: true)
        let flag = paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)
        FileManager.default.createFile(atPath: flag, contents: Data())

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-c", try defanged(), "agentwake-watchdog", String(try deadPID()), flag]))

        #expect(result.status == 0)
        #expect(result.stdout == "-n /usr/bin/pmset -a disablesleep 0 ")
        #expect(!FileManager.default.fileExists(atPath: flag))
    }

    @Test func appGoneWithoutFlagDoesNothing() throws {
        let paths = try temporaryPaths()
        let flag = paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-c", try defanged(), "agentwake-watchdog", String(try deadPID()), flag]))

        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
    }

    @Test func detachedSpawnGetsItsOwnSessionAndCanBeStopped() throws {
        let runner = SystemCommandRunner()
        let pid = try runner.spawnDetached(ExternalCommand("/bin/sleep", ["30"]))
        #expect(pid > 0)
        #expect(runner.isDetachedRunning(pid: pid))
        #expect(getsid(pid) == pid, "leader of a new session, out of the app's process group")
        runner.terminateDetached(pid: pid)
        #expect(!runner.isDetachedRunning(pid: pid))
    }
}
