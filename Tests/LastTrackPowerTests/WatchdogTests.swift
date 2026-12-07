import LastTrackCore
import LastTrackPower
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

        let heartbeat = paths.sleepDisabledHeartbeat.path(percentEncoded: false)

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", [
            "-c", try defanged(), "lasttrack-watchdog", String(try deadPID()), flag, heartbeat, "180",
        ]))

        #expect(result.status == 0)
        #expect(result.stdout == "-n /usr/bin/pmset -a disablesleep 0 ")
        #expect(!FileManager.default.fileExists(atPath: flag))
    }

    @Test func appGoneWithoutFlagDoesNothing() throws {
        let paths = try temporaryPaths()
        let flag = paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)

        let heartbeat = paths.sleepDisabledHeartbeat.path(percentEncoded: false)

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", [
            "-c", try defanged(), "lasttrack-watchdog", String(try deadPID()), flag, heartbeat, "180",
        ]))

        #expect(result.status == 0)
        #expect(result.stdout.isEmpty)
    }

    // The app stays alive in the next tests (the pid is this test process): only the heartbeat
    // can end the hold. Each pass of the loop waits 5 s, so these take real time.

    /// Starts the defanged script with its four parameters, its output in a pipe.
    private func startWatchdog(flag: String, heartbeat: String, limit: Int) throws -> (process: Process, output: Pipe) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", try defanged(), "lasttrack-watchdog", String(getpid()), flag, heartbeat, String(limit)]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        return (process, output)
    }

    private func ownedFlag() throws -> (paths: LastTrackPaths, flag: String, heartbeat: String) {
        let paths = try temporaryPaths()
        try FileManager.default.createDirectory(at: paths.applicationSupport, withIntermediateDirectories: true)
        let flag = paths.ownershipFlag(id: "test").path(percentEncoded: false)
        FileManager.default.createFile(atPath: flag, contents: Data())
        return (paths, flag, paths.sleepDisabledHeartbeat.path(percentEncoded: false))
    }

    private func waitForExit(_ process: Process, within seconds: Double) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while process.isRunning, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test func aHeartbeatTouchedOnTimeKeepsTheHold() async throws {
        let owned = try ownedFlag()
        WatchdogHeartbeat.touch(owned.paths.sleepDisabledHeartbeat)
        let watchdog = try startWatchdog(flag: owned.flag, heartbeat: owned.heartbeat, limit: 3)
        defer { if watchdog.process.isRunning { watchdog.process.terminate() } }

        // One pass of the loop, with the heartbeat touched as the ticks do.
        for _ in 0..<14 {
            WatchdogHeartbeat.touch(owned.paths.sleepDisabledHeartbeat)
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(watchdog.process.isRunning)
        #expect(FileManager.default.fileExists(atPath: owned.flag))
    }

    @Test func aHeartbeatOlderThanTheLimitReleasesWhileTheAppIsStillThere() async throws {
        let owned = try ownedFlag()
        WatchdogHeartbeat.touch(owned.paths.sleepDisabledHeartbeat)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: owned.heartbeat)
        let watchdog = try startWatchdog(flag: owned.flag, heartbeat: owned.heartbeat, limit: 8)
        defer { if watchdog.process.isRunning { watchdog.process.terminate() } }

        // The first pass (5 s) finds a heartbeat older than the limit, but the age counts from the
        // start, as it does from a wake: the app gets the whole limit to tick.
        try await Task.sleep(for: .seconds(6.5))
        #expect(watchdog.process.isRunning)
        #expect(FileManager.default.fileExists(atPath: owned.flag))

        // The second pass (10 s) is past the limit with no tick: released, flag cleared.
        try await waitForExit(watchdog.process, within: 15)
        #expect(!watchdog.process.isRunning)
        let printed = String(decoding: watchdog.output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(printed == "-n /usr/bin/pmset -a disablesleep 0 ")
        #expect(!FileManager.default.fileExists(atPath: owned.flag))
    }

    @Test func aMissingHeartbeatCountsAsOld() async throws {
        let owned = try ownedFlag()
        let watchdog = try startWatchdog(flag: owned.flag, heartbeat: owned.heartbeat, limit: 3)
        defer { if watchdog.process.isRunning { watchdog.process.terminate() } }

        try await waitForExit(watchdog.process, within: 15)
        #expect(!watchdog.process.isRunning)
        let printed = String(decoding: watchdog.output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(printed == "-n /usr/bin/pmset -a disablesleep 0 ")
        #expect(!FileManager.default.fileExists(atPath: owned.flag))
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
