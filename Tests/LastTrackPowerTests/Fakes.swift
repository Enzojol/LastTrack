import LastTrackCore
import LastTrackPower
import Foundation

/// Records every command instead of running it. Answers from `results`, default success.
final class RecordingRunner: CommandRunning {
    struct Call: Equatable {
        var at: Date
        var command: ExternalCommand
    }

    private struct State {
        var calls: [Call] = []
        var spawned: [ExternalCommand] = []
        var running: Set<Int32> = []
        var terminated: [Int32] = []
        var nextPID: Int32 = 4242
    }

    private let state = Locked(State())
    let clock: ManualWallClock
    let results: [ExternalCommand: CommandResult]
    /// Answers set during a test; they win over `results`.
    private let overrides = Locked<[ExternalCommand: CommandResult]>([:])
    /// Called after a successful `run`, e.g. to make the fake probe follow a pmset write.
    let onRun: @Sendable (ExternalCommand) -> Void
    /// Called inside `spawnDetached`, before the pid is returned.
    let onSpawn: @Sendable () -> Void
    /// A command that blocks: `run` signals `gateEntered`, then waits for `gateRelease`.
    let gate: ExternalCommand?
    let gateEntered = DispatchSemaphore(value: 0)
    let gateRelease = DispatchSemaphore(value: 0)

    init(
        clock: ManualWallClock = ManualWallClock(Date(timeIntervalSince1970: 0)),
        results: [ExternalCommand: CommandResult] = [:],
        gate: ExternalCommand? = nil,
        onRun: @escaping @Sendable (ExternalCommand) -> Void = { _ in },
        onSpawn: @escaping @Sendable () -> Void = {}
    ) {
        self.clock = clock
        self.results = results
        self.gate = gate
        self.onRun = onRun
        self.onSpawn = onSpawn
    }

    func answer(_ command: ExternalCommand, with result: CommandResult) {
        overrides.withLock { $0[command] = result }
    }

    var calls: [Call] { state.withLock { $0.calls } }
    var commands: [ExternalCommand] { calls.map(\.command) }
    var spawned: [ExternalCommand] { state.withLock { $0.spawned } }
    var terminated: [Int32] { state.withLock { $0.terminated } }

    func run(_ command: ExternalCommand) -> CommandResult {
        let now = clock.now()
        state.withLock { $0.calls.append(Call(at: now, command: command)) }
        if command == gate {
            gateEntered.signal()
            gateRelease.wait()
        }
        let result = overrides.withLock { $0[command] } ?? results[command] ?? CommandResult(status: 0)
        if result.succeeded { onRun(command) }
        return result
    }

    func spawnDetached(_ command: ExternalCommand) throws -> Int32 {
        defer { onSpawn() }
        return state.withLock { state in
            state.spawned.append(command)
            let pid = state.nextPID
            state.nextPID += 1
            state.running.insert(pid)
            return pid
        }
    }

    func isDetachedRunning(pid: Int32) -> Bool { state.withLock { $0.running.contains(pid) } }

    func terminateDetached(pid: Int32) {
        state.withLock { state in
            state.running.remove(pid)
            state.terminated.append(pid)
        }
    }
}

final class FakeProbe: PowerProbing {
    struct Values {
        var sleepDisabled: Bool?
        var lidClosed: Bool?
        var battery: BatteryReading?
        var thermal: ThermalLevel = .nominal
    }

    let values: Locked<Values>

    init(_ values: Values = Values(sleepDisabled: false, lidClosed: false)) {
        self.values = Locked(values)
    }

    func sleepDisabled() -> Bool? { values.withLock { $0.sleepDisabled } }
    func lidClosed() -> Bool? { values.withLock { $0.lidClosed } }
    func battery() -> BatteryReading? { values.withLock { $0.battery } }
    func thermal() -> ThermalLevel { values.withLock { $0.thermal } }

    func setSleepDisabled(_ value: Bool?) { values.withLock { $0.sleepDisabled = value } }
}

final class FakeAssertions: IdleAssertionCreating {
    private let state = Locked<(created: [String], released: [UInt32])>(([], []))
    var created: [String] { state.withLock { $0.created } }
    var released: [UInt32] { state.withLock { $0.released } }

    func create(name: String) -> Result<UInt32, IdleAssertionError> {
        state.withLock { $0.created.append(name) }
        return .success(77)
    }

    func release(_ id: UInt32) { state.withLock { $0.released.append(id) } }
}

final class FakeAppleEvents: ShutdownAppleEventSending {
    let clock: ManualWallClock
    let failure: AppleEventSendError?
    let answer: AppleEventPermission
    /// Runs inside `sendShutdown`, before it records or throws.
    let onSend: @Sendable () -> Void
    private let sent = Locked<[Date]>([])

    init(
        clock: ManualWallClock, failure: AppleEventSendError? = nil, answer: AppleEventPermission = .granted,
        onSend: @escaping @Sendable () -> Void = {}
    ) {
        self.clock = clock
        self.failure = failure
        self.answer = answer
        self.onSend = onSend
    }

    var sentAt: [Date] { sent.withLock { $0 } }

    func permission() -> AppleEventPermission { answer }

    func sendShutdown() throws {
        onSend()
        let now = clock.now()
        sent.withLock { $0.append(now) }
        if let failure { throw failure }
    }
}

/// A temporary home so the ownership flag lands in a throwaway folder.
func temporaryPaths() throws -> LastTrackPaths {
    let home = FileManager.default.temporaryDirectory.appending(path: "lasttrack-power-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return LastTrackPaths(home: home)
}

struct ControllerRig {
    let paths: LastTrackPaths
    let runner: RecordingRunner
    let probe: FakeProbe
    let assertions: FakeAssertions
    let log: MemoryEventLog
    let controller: SystemPowerController

    /// `followWrites`: a successful pmset write updates the fake IORegistry value.
    init(
        sleepDisabled: Bool? = false, results: [ExternalCommand: CommandResult] = [:], followWrites: Bool = true,
        userName: String = "alice", homeFolder: String = "/Users/alice", gate: ExternalCommand? = nil,
        helpers: any HelperProcessControlling = NoHelpers()
    ) throws {
        paths = try temporaryPaths()
        let probe = FakeProbe(.init(sleepDisabled: sleepDisabled, lidClosed: false))
        self.probe = probe
        runner = RecordingRunner(results: results, gate: gate) { command in
            guard followWrites else { return }
            if command.argv == PowerCommands.setSleepDisabled(true).argv { probe.setSleepDisabled(true) }
            if command.argv == PowerCommands.setSleepDisabled(false).argv { probe.setSleepDisabled(false) }
        }
        assertions = FakeAssertions()
        log = MemoryEventLog()
        let environment = SystemPowerEnvironment(
            runner: runner, probe: probe, assertions: assertions, appPID: 999, userName: userName, homeFolder: homeFolder,
            readBackAttempts: 3,
            helpers: helpers
        )
        controller = SystemPowerController(paths: paths, log: log, environment: environment)
    }

    /// Any ownership flag of this mode, legacy name included.
    var flagExists: Bool { !paths.existingOwnershipFlags().isEmpty }

    /// A flag left by a previous run: the legacy empty file, or a per-owner one naming its watchdog.
    @discardableResult
    func createFlag(watchdogPID: Int32? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: paths.applicationSupport, withIntermediateDirectories: true)
        guard let watchdogPID else {
            FileManager.default.createFile(atPath: paths.sleepDisabledOwnershipFlag.path(percentEncoded: false), contents: Data())
            return paths.sleepDisabledOwnershipFlag
        }
        let flag = paths.ownershipFlag(id: "previous-run")
        FileManager.default.createFile(atPath: flag.path(percentEncoded: false), contents: Data("app=111 watchdog=\(watchdogPID)\n".utf8))
        return flag
    }
}

let sudoRefusal = CommandResult(status: 1, stderr: "sudo: a password is required\n")

/// No helper process is ever running.
struct NoHelpers: HelperProcessControlling {
    func startTime(pid: Int32) -> Double? { nil }
    func isRunning(_ helper: HelperProcess, named name: String) -> Bool { false }
    func terminate(_ helper: HelperProcess, named name: String) -> Bool { false }
}

/// Leftover helpers that die on SIGTERM; `onTerminate` runs at the moment of the signal.
final class LeftoverHelpers: HelperProcessControlling {
    private let state: Locked<(running: [Int32: String], terminated: [Int32])>
    let onTerminate: @Sendable (Int32) -> Void

    init(running: [Int32: String], onTerminate: @escaping @Sendable (Int32) -> Void = { _ in }) {
        state = Locked((running, []))
        self.onTerminate = onTerminate
    }

    var terminated: [Int32] { state.withLock { $0.terminated } }
    func startTime(pid: Int32) -> Double? { nil }
    func isRunning(_ helper: HelperProcess, named name: String) -> Bool {
        state.withLock { $0.running[helper.pid] == name }
    }
    func terminate(_ helper: HelperProcess, named name: String) -> Bool {
        guard isRunning(helper, named: name) else { return false }
        onTerminate(helper.pid)
        state.withLock {
            $0.running[helper.pid] = nil
            $0.terminated.append(helper.pid)
        }
        return true
    }
}
