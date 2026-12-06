import AgentWakeControl
import AgentWakeCore
import Foundation
import Testing

@Test func clientFailsWhenNoSocketExists() {
    let path = FileManager.default.temporaryDirectory.appending(path: "agentwake-missing-\(UUID().uuidString).sock")
    let client = ControlClient(socketPath: path)

    #expect(throws: (any Error).self) {
        try client.send(.status, timeout: 1)
    }
}
