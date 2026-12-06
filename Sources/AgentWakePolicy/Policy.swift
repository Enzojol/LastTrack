import AgentWakeCore
import Foundation

/// The decision state machine. Pure: no clock, no I/O, no globals.
///
/// Owner of AgentWakePolicy must make `step` implement SPEC.md "Decisions":
/// - apply `input.commands` in order first. `setLidAwake` updates a copy of the settings,
///   emits `.saveSettings`, and that copy is used for the rest of the step;
///   `armShutdown(grace)` -> `.armed(grace: grace ?? settings.grace, workSeen: <work present now>,
///   idleSince: nil)`; `disarmShutdown` and `cancelCountdown` -> `.disarmed` (+ `.countdownStopped`
///   if a countdown was running). Arming while armed or counting keeps the current state.
/// - work present = `WorkRule.isWorkPresent(input.work, now:, waitingPatience: settings.waitingPatience)`;
///   record `lastWorkAt = now` when present.
/// - lid-awake: `.off` when the switch is off; `.needsPermission` when on and
///   `input.privilege != .installed`; guards (battery: on battery and percent < batteryFloor;
///   thermal: `isHot`) move to `.releasedBattery(percent)` / `.releasedThermal` and leave only when
///   the guard clears with hysteresis (on AC or percent >= floor + `Tunables.batteryHysteresis`;
///   thermal `hasCooledDown`); otherwise `.holding` when scope is `always`, or work is present, or
///   `now - lastWorkAt < Tunables.lidAwakeTail`, else `.ready`.
///   Hold <=> state is `.holding`. Emit `.setSleepDisabled(hold)` and `.holdIdleAssertion(hold)`
///   only when hold differs from `sleepDisabledRequested` / `idleAssertionHeld`, then update those.
/// - shutdown: armed and work present -> `workSeen = true`, `idleSince = nil`; armed, workSeen,
///   no work -> `idleSince = idleSince ?? now`; when `now - idleSince >= grace` -> `.countdown(endsAt:
///   now + Tunables.countdownDuration)` + `.countdownStarted`; countdown and work present -> back to
///   `.armed(workSeen: true, idleSince: nil)` + `.countdownStopped`; countdown reaching `endsAt` ->
///   `.setSleepDisabled(false)` if requested, then `.shutdown`, state `.disarmed`.
/// - emit one `.log` line per state change (English, no transcript contents).
/// Same input, same output: the app's correctness rests on this being deterministic.
public enum Policy {
    public static func step(_ state: PolicyState, _ input: PolicyInput) -> PolicyStep {
        // Stub: holds nothing, changes nothing.
        PolicyStep(state: state, effects: [])
    }
}
