import LastTrackCore
import Foundation
import Testing

@testable import LastTrackApp

/// What the countdown alert does when it is asked to show a countdown again.
@Suite struct CountdownPanelChangeTests {
    private let end = Date(timeIntervalSince1970: 1_800_000_060)

    @Test func nothingOnScreenMeansShowingIt() {
        #expect(CountdownPanelChange.between(shown: nil, endsAt: end, kind: .endAction(.shutdown)) == .present)
    }

    @Test func theSameCountdownAgainChangesNothing() {
        let shown = CountdownPanelChange.Shown(endsAt: end, kind: .endAction(.shutdown))
        #expect(CountdownPanelChange.between(shown: shown, endsAt: end, kind: .endAction(.shutdown)) == .keep)
        let pending = CountdownPanelChange.Shown(endsAt: end, kind: .pendingSleep)
        #expect(CountdownPanelChange.between(shown: pending, endsAt: end, kind: .pendingSleep) == .keep)
    }

    @Test func aNewEndTimeIsANewCountdown() {
        let shown = CountdownPanelChange.Shown(endsAt: end, kind: .endAction(.shutdown))
        #expect(CountdownPanelChange.between(shown: shown, endsAt: end + 60, kind: .endAction(.shutdown)) == .present)
        #expect(CountdownPanelChange.between(shown: shown, endsAt: end + 60, kind: .endAction(.sleep)) == .present)
    }

    @Test func aNewWordingOfTheSameCountdownIsUpdatedInPlace() {
        // The Automation permission changed during the countdown: same end, other words.
        let shown = CountdownPanelChange.Shown(endsAt: end, kind: .endAction(.shutdown))
        #expect(CountdownPanelChange.between(shown: shown, endsAt: end, kind: .endAction(.sleep)) == .updateInPlace)
        let sleeping = CountdownPanelChange.Shown(endsAt: end, kind: .endAction(.sleep))
        #expect(CountdownPanelChange.between(shown: sleeping, endsAt: end, kind: .endAction(.shutdown)) == .updateInPlace)
        #expect(CountdownPanelChange.between(shown: shown, endsAt: end, kind: .pendingSleep) == .updateInPlace)
    }
}
