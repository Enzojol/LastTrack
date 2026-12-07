import LastTrackCore
import Foundation
import Testing

/// A suite named by an absolute path is stored at that path, so a throwaway suite lives in a temp
/// folder instead of leaving a plist in ~/Library/Preferences.
func throwawaySuite() -> (name: String, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appending(path: "lt-prefs-\(UUID().uuidString)", directoryHint: .isDirectory)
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

    /// A floor of 0 would never release the lid-closed hold on battery: a stored value under 5 comes
    /// back as 5.
    @Test(arguments: [0, 4, -10])
    func aStoredBatteryFloorUnderFiveLoadsAsFive(stored: Int) throws {
        let suite = throwawaySuite()
        let defaults = try #require(UserDefaults(suiteName: suite.name))
        defer { try? FileManager.default.removeItem(at: suite.folder) }
        defaults.set(stored, forKey: Settings.Key.batteryFloor)

        #expect(Settings.load(from: defaults).batteryFloor == 5)
        #expect(Settings(batteryFloor: stored).clamped().batteryFloor == 5)
        #expect(Settings.batteryFloorRange == 5...95)
    }
}

@Suite struct DisplayStates {
    @Test(arguments: [
        (LidAwakeState.off, "off", "inactif", "off"),
        (.holding, "on", "actif", "holding"),
        (.ready, "ready, no agents", "prêt, aucun agent", "ready"),
        (.needsPermission, "permission needed", "autorisation requise", "needsPermission"),
        (.releasedBattery(percent: 12), "paused: battery at 12%", fr("coupé : batterie 12 %"), "releasedBattery"),
        (.releasedBattery(percent: nil), "paused: battery unreadable", fr("coupé : batterie illisible"), "releasedBattery"),
        (.releasedThermal, "paused: Mac too hot", fr("coupé : température"), "releasedThermal"),
    ])
    func lidAwakeLines(state: LidAwakeState, english: String, inFrench: String, code: String) {
        #expect(state.detail == english)
        #expect(french { state.detail } == inFrench)
        // The code is machine output: the same in every language.
        #expect(state.code == code)
        #expect(french { state.code } == code)
        #expect(state.switchIsOn == (state != .off))
    }

    @Test(arguments: [
        (IdleAwakeState.off, "setting off: idle sleep can still happen while agents work",
         fr("réglage coupé : la veille automatique reste possible pendant le travail")),
        (.ready, "idle sleep allowed: no agents", fr("veille automatique possible : aucun agent")),
        (.holding, "idle sleep prevented: agents at work", fr("veille automatique empêchée : agents au travail")),
        (.releasedBattery(percent: 9), "idle sleep allowed: battery at 9%", fr("veille automatique possible : batterie 9 %")),
        (.releasedThermal, "idle sleep allowed: Mac too hot", fr("veille automatique possible : température")),
    ])
    func idleSleepLines(state: IdleAwakeState, english: String, inFrench: String) {
        #expect(state.detail == english)
        #expect(french { state.detail } == inFrench)
    }

    @Test func shutdownLines() {
        let disarmed = ShutdownDisplay(.disarmed, now: t0)
        let waiting = ShutdownDisplay(.armed(grace: 120, workSeen: false, idleSince: nil), now: t0)
        let armed = ShutdownDisplay(.armed(grace: 120, workSeen: true, idleSince: t0), now: t0)
        let countdown = ShutdownDisplay(.countdown(grace: 120, endsAt: t0 + 43), now: t0)
        #expect(disarmed.detail == "off")
        #expect(waiting.detail == "armed, waiting for an agent")
        #expect(armed.detail == "armed, shuts down 2 min after the last agent")
        #expect(countdown.detail == "shutting down in 43 s")
        french {
            #expect(disarmed.detail == "désarmé")
            #expect(waiting.detail == "armé, attend un agent")
            #expect(armed.detail == "armé, extinction 2 min après le dernier agent")
            #expect(countdown.detail == "extinction dans 43 s")
        }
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
