import Darwin
import Foundation
import Synchronization

/// One external program invocation: an absolute path and an argument array, never a shell string.
public struct ExternalCommand: Equatable, Hashable, Sendable {
    public var executable: String
    public var arguments: [String]

    public init(_ executable: String, _ arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    public var argv: [String] { [executable] + arguments }

    /// Human-readable form for logs ("/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1").
    public var commandLine: String { argv.joined(separator: " ") }
}

public struct CommandResult: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String

    public init(status: Int32, stdout: String = "", stderr: String = "") {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool { status == 0 }
}

public enum CommandRunnerError: Error, Equatable, Sendable {
    case relativeExecutable(String)
    case spawnFailed(command: String, errno: Int32)
}

/// The only way AgentWakePower starts a process. Injected so tests assert the exact argv and
/// nothing is ever executed by them.
public protocol CommandRunning: Sendable {
    /// Runs to completion with stdin closed and returns its status and output.
    func run(_ command: ExternalCommand) -> CommandResult
    /// Starts a process in its own session that outlives the app; returns its pid.
    func spawnDetached(_ command: ExternalCommand) throws -> Int32
    /// True while a process started by `spawnDetached` has not exited (reaps it once it has).
    func isDetachedRunning(pid: Int32) -> Bool
    /// Stops a process started by `spawnDetached` and reaps it.
    func terminateDetached(pid: Int32)
}

/// Real runner: Foundation `Process` for synchronous commands, `posix_spawn` for detached ones.
public struct SystemCommandRunner: CommandRunning {
    public init() {}

    public func run(_ command: ExternalCommand) -> CommandResult {
        guard command.executable.hasPrefix("/") else {
            return CommandResult(status: 127, stderr: "refused: relative executable \(command.executable)")
        }
        let process = Process()
        process.executableURL = URL(filePath: command.executable)
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            return CommandResult(status: 127, stderr: "\(error)")
        }
        // Drain stderr concurrently so neither pipe can fill up and block the child.
        let errData = Mutex<Data>(Data())
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            let data = err.fileHandleForReading.readDataToEndOfFile()
            errData.withLock { $0 = data }
            group.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData.withLock { $0 }, as: UTF8.self)
        )
    }

    public func spawnDetached(_ command: ExternalCommand) throws -> Int32 {
        guard command.executable.hasPrefix("/") else {
            throw CommandRunnerError.relativeExecutable(command.executable)
        }
        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // New session: launchd tearing down the app's process group must not take the watchdog
        // with it. Default signal dispositions: the app may ignore SIGTERM, which exec inherits.
        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(flags))
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

        let cArgs = command.argv.map { strdup($0) }
        defer { cArgs.forEach { free($0) } }
        var argv: [UnsafeMutablePointer<CChar>?] = cArgs + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = [strdup("PATH=/usr/bin:/bin:/usr/sbin:/sbin"), nil]
        defer { envp.forEach { free($0) } }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, command.executable, &actions, &attributes, &argv, &envp)
        guard status == 0 else {
            throw CommandRunnerError.spawnFailed(command: command.commandLine, errno: status)
        }
        return pid
    }

    public func isDetachedRunning(pid: Int32) -> Bool {
        var status: Int32 = 0
        let result = waitpid(pid, &status, WNOHANG)
        return result == 0
    }

    public func terminateDetached(pid: Int32) {
        guard isDetachedRunning(pid: pid) else { return }
        kill(pid, SIGTERM)
        // The shell dies at once on SIGTERM; bound the wait anyway so a stuck child cannot hang us.
        for _ in 0..<50 {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) != 0 { return }
            usleep(20_000)
        }
    }
}
