import AgentWakeCore
import AgentWakePower
import Foundation
import Synchronization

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

    private let state = Mutex(State())
    let clock: ManualWallClock
    let results: [ExternalCommand: CommandResult]
    /// Called after a successful `run`, e.g. to make the fake probe follow a pmset write.
    let onRun: @Sendable (ExternalCommand) -> Void
    /// A command that blocks: `run` signals `gateEntered`, then waits for `gateRelease`.
    let gate: ExternalCommand?
    let gateEntered = DispatchSemaphore(value: 0)
    let gateRelease = DispatchSemaphore(value: 0)

    init(
        clock: ManualWallClock = ManualWallClock(Date(timeIntervalSince1970: 0)),
        results: [ExternalCommand: CommandResult] = [:],
        gate: ExternalCommand? = nil,
        onRun: @escaping @Sendable (ExternalCommand) -> Void = { _ in }
    ) {
        self.clock = clock
        self.results = results
        self.gate = gate
        self.onRun = onRun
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
        let result = results[command] ?? CommandResult(status: 0)
        if result.succeeded { onRun(command) }
        return result
    }

    func spawnDetached(_ command: ExternalCommand) throws -> Int32 {
        state.withLock { state in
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

    let values: Mutex<Values>

    init(_ values: Values = Values(sleepDisabled: false, lidClosed: false)) {
        self.values = Mutex(values)
    }

    func sleepDisabled() -> Bool? { values.withLock { $0.sleepDisabled } }
    func lidClosed() -> Bool? { values.withLock { $0.lidClosed } }
    func battery() -> BatteryReading? { values.withLock { $0.battery } }
    func thermal() -> ThermalLevel { values.withLock { $0.thermal } }

    func setSleepDisabled(_ value: Bool?) { values.withLock { $0.sleepDisabled = value } }
}

final class FakeAssertions: IdleAssertionCreating {
    private let state = Mutex<(created: [String], released: [UInt32])>(([], []))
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
    private let sent = Mutex<[Date]>([])

    init(clock: ManualWallClock, failure: AppleEventSendError? = nil, answer: AppleEventPermission = .granted) {
        self.clock = clock
        self.failure = failure
        self.answer = answer
    }

    var sentAt: [Date] { sent.withLock { $0 } }

    func permission() -> AppleEventPermission { answer }

    func sendShutdown() throws {
        let now = clock.now()
        sent.withLock { $0.append(now) }
        if let failure { throw failure }
    }
}

/// Advances the fake clock instead of sleeping.
final class FakePauser: ShutdownPausing {
    let clock: ManualWallClock
    private let pauses = Mutex<[TimeInterval]>([])

    init(clock: ManualWallClock) { self.clock = clock }

    var requested: [TimeInterval] { pauses.withLock { $0 } }

    func pause(seconds: TimeInterval) async {
        pauses.withLock { $0.append(seconds) }
        clock.advance(by: seconds)
    }
}

/// A temporary home so the ownership flag lands in a throwaway folder.
func temporaryPaths() throws -> AgentWakePaths {
    let home = FileManager.default.temporaryDirectory.appending(path: "agentwake-power-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return AgentWakePaths(home: home)
}

struct ControllerRig {
    let paths: AgentWakePaths
    let runner: RecordingRunner
    let probe: FakeProbe
    let assertions: FakeAssertions
    let log: MemoryEventLog
    let controller: SystemPowerController

    /// `followWrites`: a successful pmset write updates the fake IORegistry value.
    init(
        sleepDisabled: Bool? = false, results: [ExternalCommand: CommandResult] = [:], followWrites: Bool = true,
        userName: String = "alice", gate: ExternalCommand? = nil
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
            runner: runner, probe: probe, assertions: assertions, appPID: 999, userName: userName, readBackAttempts: 3
        )
        controller = SystemPowerController(paths: paths, log: log, environment: environment)
    }

    var flagExists: Bool { FileManager.default.fileExists(atPath: paths.sleepDisabledOwnershipFlag.path(percentEncoded: false)) }

    func createFlag() throws {
        try FileManager.default.createDirectory(at: paths.applicationSupport, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: paths.sleepDisabledOwnershipFlag.path(percentEncoded: false), contents: Data())
    }
}

let sudoRefusal = CommandResult(status: 1, stderr: "sudo: a password is required\n")
