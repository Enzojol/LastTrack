import Darwin
import Foundation
import Synchronization

/// One external program invocation: an absolute path and an argument array, never a shell string.
public struct ExternalCommand: Equatable, Hashable, Sendable {
    public var executable: String
    public var arguments: [String]
    /// Seconds `run` waits before giving up on the process; nil waits for ever (only the
    /// administrator prompt, which stays open while the owner reads it).
    public var timeout: TimeInterval?

    /// Default deadline: long enough for a pmset write, short enough that a hung sudo cannot
    /// freeze a tick or a quit.
    public static let defaultTimeout: TimeInterval = 15

    public init(_ executable: String, _ arguments: [String], timeout: TimeInterval? = ExternalCommand.defaultTimeout) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
    }

    /// The same command with another deadline.
    public func withTimeout(_ seconds: TimeInterval?) -> ExternalCommand {
        var copy = self
        copy.timeout = seconds
        return copy
    }

    public var argv: [String] { [executable] + arguments }

    /// Human-readable form for logs ("/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1").
    public var commandLine: String { argv.joined(separator: " ") }
}

public struct CommandResult: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    /// The deadline passed: the outcome is unknown (the process may still be running).
    public var timedOut: Bool

    public init(status: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }

    public var succeeded: Bool { status == 0 && !timedOut }

    /// What `run` returns when `command.timeout` passed.
    public static let timeout = CommandResult(status: 124, stderr: "timeout", timedOut: true)
}

public enum CommandRunnerError: Error, Equatable, Sendable {
    case relativeExecutable(String)
    case spawnFailed(command: String, errno: Int32)
}

/// The only way AgentWakePower starts a process. Injected so tests assert the exact argv and
/// nothing is ever executed by them.
public protocol CommandRunning: Sendable {
    /// Runs with stdin closed and returns its status and output, or `CommandResult.timeout` once
    /// `command.timeout` has passed (the process is then signalled and left behind, never joined).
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
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        // Both pipes are drained by readability handlers, so neither can fill up and block the
        // child, and nothing here blocks in read(2): a timeout can drop the handlers and close.
        let outData = PipeCollector(out.fileHandleForReading)
        let errData = PipeCollector(err.fileHandleForReading)
        do {
            try process.run()
        } catch {
            outData.abandon()
            errData.abandon()
            return CommandResult(status: 127, stderr: "\(error)")
        }

        let deadline: DispatchTime = command.timeout.map { .now() + max(0, $0) } ?? .distantFuture
        guard exited.wait(timeout: deadline) == .success else {
            Self.stop(process, exited: exited)
            outData.abandon()
            errData.abandon()
            return .timeout
        }
        // The process is gone; a grandchild may still hold a pipe open, so EOF is awaited only
        // until the same deadline.
        let finished = outData.waitForEnd(until: deadline) && errData.waitForEnd(until: deadline)
        if !finished {
            outData.abandon()
            errData.abandon()
        }
        return CommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: outData.data, as: UTF8.self),
            stderr: String(decoding: errData.data, as: UTF8.self)
        )
    }

    /// SIGTERM, then SIGKILL after a short grace. A setuid child (sudo) may refuse both with
    /// EPERM, so the caller never waits for the outcome beyond this.
    private static func stop(_ process: Process, exited: DispatchSemaphore) {
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        kill(pid, SIGTERM)
        if exited.wait(timeout: .now() + 0.5) == .success { return }
        kill(pid, SIGKILL)
        _ = exited.wait(timeout: .now() + 0.5)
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

/// Collects everything a pipe delivers through its readability handler, until EOF or `abandon`.
private final class PipeCollector: Sendable {
    private struct State {
        var data = Data()
        var ended = false
    }

    private let handle: FileHandle
    private let state = Mutex(State())
    private let ended = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let chunk = handle.availableData
            if chunk.isEmpty {
                self.finish()
            } else {
                self.state.withLock { $0.data.append(chunk) }
            }
        }
    }

    var data: Data { state.withLock { $0.data } }

    /// True once EOF was seen before `deadline`.
    func waitForEnd(until deadline: DispatchTime) -> Bool {
        if state.withLock({ $0.ended }) { return true }
        guard ended.wait(timeout: deadline) == .success else { return false }
        ended.signal()
        return true
    }

    /// Stops reading and closes the read end; whatever arrived so far is kept.
    func abandon() {
        finish()
    }

    private func finish() {
        let first = state.withLock { state -> Bool in
            defer { state.ended = true }
            return !state.ended
        }
        guard first else { return }
        handle.readabilityHandler = nil
        try? handle.close()
        ended.signal()
    }
}
