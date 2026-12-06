import AgentWakeCore
import AgentWakeUI
import SwiftUI
import Testing

@MainActor
@Test func popoverBuildsFromBothSamples() {
    let busy = PopoverView(state: .sampleBusyNight(), actions: .noop)
    let empty = PopoverView(state: .sampleEmpty(), actions: .noop)

    #expect(busy.state.agentCount > 0)
    #expect(empty.state.isEmpty)
    _ = busy.body
    _ = empty.body
}
