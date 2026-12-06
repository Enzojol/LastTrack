import AgentWakeCore
import Foundation
import Testing

/// A suite named by an absolute path is stored at that path, so a throwaway suite lives in a temp
/// folder instead of leaving a plist in ~/Library/Preferences.
func throwawaySuite() -> (name: String, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appending(path: "aw-prefs-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return (folder.appending(path: "settings").path, folder)
}

@Suite struct SettingsDefaults {
    @Test func specDefaults() {
        let s = Settings.defaults
        #expect(s.lidAwake == false)
        #expect(s.lidAwakeScope == .agents)
        #expect(s.batteryFloor == 15)
        #expect(s.grace == 120)
        #expect(s.waitingPatience == 600)
    }

    @Test func userDefaultsRoundTrip() throws {
        let suite = throwawaySuite()
        let defaults = try #require(UserDefaults(suiteName: suite.name))
        defer { try? FileManager.default.removeItem(at: suite.folder) }

        #expect(Settings.load(from: defaults) == .defaults)

        let custom = Settings(
            lidAwake: true, lidAwakeScope: .always, batteryFloor: 25, grace: 300, waitingPatience: 120,
            keepAwakeWhileWorking: false)
        custom.save(to: defaults)
        #expect(Settings.load(from: defaults) == custom)
    }

    @Test func keepAwakeWhileWorkingIsOnWhenTheKeyIsMissing() throws {
        let suite = throwawaySuite()
        let defaults = try #require(UserDefaults(suiteName: suite.name))
        defer { try? FileManager.default.removeItem(at: suite.folder) }
        // A settings file written before the key existed.
        defaults.set(true, forKey: Settings.Key.lidAwake)
        defaults.set(90.0, forKey: Settings.Key.grace)
        #expect(Settings.load(from: defaults).keepAwakeWhileWorking)
        defaults.set("yes", forKey: Settings.Key.keepAwakeWhileWorking)
        #expect(Settings.load(from: defaults).keepAwakeWhileWorking, "malformed falls back to the default")
        defaults.set(false, forKey: Settings.Key.keepAwakeWhileWorking)
        #expect(!Settings.load(from: defaults).keepAwakeWhileWorking)
    }

    @Test func malformedValuesFallBackOrClamp() throws {
        let suite = throwawaySuite()
        let defaults = try #require(UserDefaults(suiteName: suite.name))
        defer { try? FileManager.default.removeItem(at: suite.folder) }
        defaults.set("sometimes", forKey: Settings.Key.lidAwakeScope)
        defaults.set(400, forKey: Settings.Key.batteryFloor)
        defaults.set(-10.0, forKey: Settings.Key.grace)

        let loaded = Settings.load(from: defaults)
        #expect(loaded.lidAwakeScope == .agents)
        #expect(loaded.batteryFloor == 95)
        #expect(loaded.grace == 0)
    }
}

@Suite struct DisplayStates {
    @Test(arguments: [
        (LidAwakeState.off, "inactif", "off"),
        (.holding, "actif", "holding"),
        (.ready, "prêt, aucun agent", "ready"),
        (.needsPermission, "autorisation requise", "needsPermission"),
        (.releasedBattery(percent: 12), "coupé : batterie 12 %", "releasedBattery"),
        (.releasedThermal, "coupé : température", "releasedThermal"),
    ])
    func lidAwakeLines(state: LidAwakeState, detail: String, code: String) {
        #expect(state.detail == detail)
        #expect(state.code == code)
        #expect(state.switchIsOn == (state != .off))
    }

    @Test func shutdownLines() {
        #expect(ShutdownDisplay(.disarmed, now: t0).detail == "désarmé")
        #expect(ShutdownDisplay(.armed(grace: 120, workSeen: false, idleSince: nil), now: t0).detail == "armé, attend un agent")
        #expect(ShutdownDisplay(.armed(grace: 120, workSeen: true, idleSince: t0), now: t0).detail
            == "armé, extinction 2 min après le dernier agent")
        #expect(ShutdownDisplay(.countdown(grace: 120, endsAt: t0 + 43), now: t0).detail == "extinction dans 43 s")
    }

    @Test func countdownRoundsUpAndNeverGoesNegative() {
        #expect(ShutdownDisplay(.countdown(grace: 120, endsAt: t0 + 42.2), now: t0) == .countdown(secondsLeft: 43))
        #expect(ShutdownDisplay(.countdown(grace: 120, endsAt: t0), now: t0 + 5) == .countdown(secondsLeft: 0))
    }

    @Test func initialPolicyStateIsSafe() {
        let s = PolicyState.initial
        #expect(s.lidAwake == .off)
        #expect(s.shutdown == .disarmed)
        #expect(!s.sleepDisabledRequested)
        #expect(!s.idleAssertionHeld)
    }

    @Test func barSymbolPriority() {
        #expect(BarItemState(agentCount: 0, lidAwake: .off, shutdown: .disarmed) == BarItemState(symbol: .idle, count: nil))
        #expect(BarItemState(agentCount: 3, lidAwake: .ready, shutdown: .disarmed) == BarItemState(symbol: .working, count: 3))
        #expect(BarItemState(agentCount: 3, lidAwake: .holding, shutdown: .disarmed).symbol == .heldAwake)
        #expect(BarItemState(agentCount: 3, lidAwake: .holding, shutdown: .countdown(grace: 1, endsAt: t0)).symbol == .shutdownArmed)
    }
}
