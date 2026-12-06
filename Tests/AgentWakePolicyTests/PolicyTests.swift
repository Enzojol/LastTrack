import AgentWakeCore
import AgentWakePolicy
import Foundation
import Testing

@Test func idleLaunchWithEverythingOffHasNoEffect() {
    let input = PolicyInput(
        now: Date(timeIntervalSince1970: 1_796_524_340), work: .none, power: .unknown,
        settings: .defaults, privilege: .installed)

    let step = Policy.step(.initial, input)

    #expect(step.state == .initial)
    #expect(!step.effects.contains(.setSleepDisabled(true)))
    #expect(!step.effects.contains(.shutdown))
}
