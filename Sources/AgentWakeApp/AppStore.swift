import AgentWakeControl
import AgentWakeCore
import AgentWakePolicy
import AgentWakePower
import AgentWakeScan
import AgentWakeUI
import Foundation
import Observation

/// Everything the store talks to, injected so a dry-run or test configuration is one value.
struct AppDependencies: Sendable {
    var paths: AgentWakePaths
    var scanner: SessionScanner
    var power: any PowerControlling
    var shutdown: any ShutdownExecuting
    var log: any EventLogging
    var clock: any WallClock
    var dryRun: Bool

    /// Production wiring; `dryRun` swaps every system action for a log line.
    static func live(dryRun: Bool) -> AppDependencies {
        let paths = AgentWakePaths.current
        // Stub: the owner replaces this with a file logger writing `paths.logFile`.
        let log = MemoryEventLog()
        let power = PowerModule.controller(dryRun: dryRun, paths: paths, log: log)
        return AppDependencies(
            paths: paths,
            scanner: SessionScanner(paths: paths, processes: SystemProcessInspector()),
            power: power,
            shutdown: PowerModule.shutdownExecutor(dryRun: dryRun, power: power, log: log),
            log: log,
            clock: SystemWallClock(),
            dryRun: dryRun)
    }
}

/// The app's single source of truth.
///
/// Owner of AgentWakeApp must make it:
/// - `start()`: `power.reconcileAtLaunch(wantSleepDisabled: false)`, start `ControlServer` on
///   `paths.controlSocket` with `handle(_:)`, and a `Tunables.tickInterval` timer calling `tick()`;
///   install SIGTERM handling that resets SleepDisabled when owned;
/// - `tick()`: run `scanner.scan()` off the main actor, read `power.readings()` and
///   `power.privilegeStatus()`, call `Policy.step` with `Settings.load(from: .standard)` and the
///   queued commands, execute the effects in order (`setSleepDisabled` -> log a mismatch,
///   `holdIdleAssertion`, `shutdown` -> `shutdown.execute()`, `saveSettings` -> `save(to:)`,
///   `countdownStarted/Stopped` -> countdown panel and sound, `log` -> log file), then publish
///   `popover` with `PopoverState(snapshot:policy:settings:power:now:launchAtLogin:dryRun:)`;
/// - `perform(_:)`: queue a command and tick immediately so the UI answers at once;
/// - `handle(_:)`: control requests: `.status` -> `StatusReport(app: .running, ...)`, mutating
///   requests -> perform then answer the new status (`.permissionMissing` failure when lid-awake
///   is asked without the sudoers rule), `.doctor` -> `DoctorReport`;
/// - `stop()`: stop timer and server, reset SleepDisabled if owned, release the assertion.
/// One log line per state change, never transcript contents.
@MainActor
@Observable
final class AppStore {
    private(set) var popover: PopoverState
    private(set) var policy: PolicyState = .initial
    let dependencies: AppDependencies

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        popover = PopoverState(
            snapshot: .empty(at: dependencies.clock.now()), policy: .initial, settings: .defaults,
            power: .unknown, now: dependencies.clock.now(), launchAtLogin: false, dryRun: dependencies.dryRun)
    }

    func start() {
        // Stub.
    }

    func stop() {
        // Stub.
    }

    func tick() {
        // Stub.
    }

    func perform(_ command: UserCommand) {
        // Stub.
    }

    nonisolated func handle(_ request: ControlRequest) async -> ControlResponse {
        .failure(.notImplemented, "Pas encore disponible.")
    }

    var actions: PopoverActions {
        PopoverActions(
            setShutdownArmed: { [weak self] armed in self?.perform(armed ? .armShutdown(grace: nil) : .disarmShutdown) },
            setLidAwake: { [weak self] on in self?.perform(.setLidAwake(on: on, scope: nil)) },
            requestPermission: {},
            cancelCountdown: { [weak self] in self?.perform(.cancelCountdown) },
            setLaunchAtLogin: { _ in },
            quit: {})
    }
}
