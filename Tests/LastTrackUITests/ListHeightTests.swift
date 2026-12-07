import AppKit
import Foundation
import LastTrackCore
import SwiftUI
import Testing

@testable import LastTrackUI

// The panel is as tall as its content wants, whatever height it is offered. A window that sizes
// itself from the smallest height of the hosting view once squeezed the list of agents to a sliver
// while the rest of the panel kept its size; the stills never showed it, because they are drawn
// with `staticRender`, whose list has a fixed height.

private let proposedHeights: [CGFloat] = [0, 300, 5000]

@MainActor
private func panelHeight(_ state: PopoverState, now: Date, live: Bool, proposing height: CGFloat) -> CGFloat {
    _ = NSApplication.shared
    let view = PreviewRenderer.popover(state, now: now)
        .environment(\.staticRender, !live)
        .environment(\.motionClock, .frozen(at: now))
    let host = NSHostingController(rootView: view)
    return host.sizeThatFits(in: CGSize(width: Metrics.panelWidth, height: height)).height
}

/// The height the stills are drawn at: the panel's own preferred height, as `PreviewRenderer` measures it.
@MainActor
private func preferredHeight(_ state: PopoverState, now: Date, live: Bool) -> CGFloat {
    _ = NSApplication.shared
    let view = PreviewRenderer.popover(state, now: now)
        .environment(\.staticRender, !live)
        .environment(\.motionClock, .frozen(at: now))
    return NSHostingView(rootView: view).fittingSize.height
}

/// The busy night's list made taller than `Metrics.listMaxHeight`: many sessions, each with children.
private func tallState(now: Date) -> PopoverState {
    var state = PopoverState.sampleBusyNight(now: now)
    let template = state.sessions[0]
    state.sessions = (0..<8).map { index in
        var session = template
        session.id = "tall-\(index)"
        session.name = "Session \(index)"
        session.children = (0..<4).map { child in
            let age: TimeInterval = 60 * TimeInterval(child + 1)
            return PopoverState.ChildRow(id: "tall-\(index)-\(child)", name: "Subagent \(child)", kind: .agent, since: now - age)
        }
        return session
    }
    return state
}

/// One session, no subagent, no note: the shortest list there is.
private func oneSessionState(now: Date) -> PopoverState {
    var state = PopoverState.sampleBusyNight(now: now)
    state.sessions = [.init(id: "only", name: "Only session", since: now - 125)]
    state.waiting = []
    state.agentCount = 1
    return state
}

@MainActor
@Test func theLivePanelIsAsTallAsItsContentForAnyOfferedHeight() {
    let now = Date()
    for reviewCase in PreviewRenderer.ReviewCase.allCases {
        let state = PreviewRenderer.state(for: reviewCase, now: now)
        let heights = proposedHeights.map { panelHeight(state, now: now, live: true, proposing: $0) }
        #expect(Set(heights).count == 1, "\(reviewCase.rawValue): \(heights) for \(proposedHeights)")
    }
}

// A drift guard: it compares the ideal heights, which were right before the fix too, so it does not
// reproduce the squeeze; the tests that propose a small height do.
@MainActor
@Test func theLivePanelIsAsTallAsItsStillRender() {
    let now = Date()
    for reviewCase in PreviewRenderer.ReviewCase.allCases {
        let state = PreviewRenderer.state(for: reviewCase, now: now)
        let live = preferredHeight(state, now: now, live: true)
        let still = preferredHeight(state, now: now, live: false)
        #expect(abs(live - still) < 0.5, "\(reviewCase.rawValue): live \(live), still \(still)")
    }
}

@MainActor
@Test func aListPastTheMaximumIsExactlyTheMaximumTallForAnyOfferedHeight() {
    let now = Date()
    let state = tallState(now: now)
    let heights = proposedHeights.map { panelHeight(state, now: now, live: true, proposing: $0) }
    #expect(Set(heights).count == 1, "\(heights) for \(proposedHeights)")

    // The still clips its list at the maximum, so it shows how tall the panel is with a full list.
    let still = preferredHeight(state, now: now, live: false)
    #expect(abs(preferredHeight(state, now: now, live: true) - still) < 0.5, "live and still differ")
    // `sizeThatFits` is not rounded up to whole pixels as `fittingSize` is.
    #expect(abs(heights[0] - still) <= 1, "live \(heights[0]), still \(still)")

    // The list itself, without the negative padding that lets the hovered fills reach past the text.
    for height in proposedHeights {
        let list = AgentList(state: state, now: now)
            .environment(\.staticRender, false)
        let size = NSHostingController(rootView: list).sizeThatFits(in: CGSize(width: Metrics.panelWidth, height: height))
        #expect(abs(size.height + 2 * AgentList.rowPadding - Metrics.listMaxHeight) < 0.5, Comment(rawValue: "list \(size.height) for \(height)"))
    }
}

@MainActor
@Test func aSingleSessionWithoutSubagentsIsStableForAnyOfferedHeight() {
    let now = Date()
    let state = oneSessionState(now: now)
    let heights = proposedHeights.map { panelHeight(state, now: now, live: true, proposing: $0) }
    #expect(Set(heights).count == 1, "\(heights) for \(proposedHeights)")
    let still = preferredHeight(state, now: now, live: false)
    // `sizeThatFits` is not rounded up to whole pixels as `fittingSize` is.
    #expect(abs(heights[0] - still) <= 1, "live \(heights[0]), still \(still)")
}

/// Every `NSScrollView` under `view`.
@MainActor
private func scrollViews(in view: NSView) -> [NSScrollView] {
    let own = (view as? NSScrollView).map { [$0] } ?? []
    return own + view.subviews.flatMap { scrollViews(in: $0) }
}

/// A `CappedHeight` around a list of rows `rowsHeight` tall, hosted at the height it reports and laid
/// out, with the scroll views that ended up in it.
@MainActor
private func scrollViewsOfCappedRows(height rowsHeight: CGFloat, cap: CGFloat) -> (scrollViews: [NSScrollView], hostHeight: CGFloat) {
    _ = NSApplication.shared
    let rows = Color.clear.frame(width: 100, height: rowsHeight)
    let view = CappedHeight(cap: cap) {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView(.vertical) { rows }
        }
    }
    let size = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 100, height: 0))
    let host = NSHostingView(rootView: view)
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    return (scrollViews(in: host), size.height)
}

@MainActor
@Test func rowsThatFitTheCapAreShownPlainAndNotScrolled() {
    let cap = Metrics.listMaxHeight
    // Well under the cap, exactly as tall as it, and a fraction over it as pixel rounding leaves them.
    for rows in [100, cap - 0.25, cap, cap + 0.25, cap + CappedHeight.tolerance] {
        let result = scrollViewsOfCappedRows(height: rows, cap: cap)
        #expect(result.scrollViews.isEmpty, "rows \(rows): scroll view shown")
        #expect(result.hostHeight <= cap, "rows \(rows): reported \(result.hostHeight)")
    }
}

@MainActor
@Test func rowsPastTheCapScrollWithoutDrawingPastIt() {
    let cap = Metrics.listMaxHeight
    for rows in [cap + 1, cap * 2] {
        let result = scrollViewsOfCappedRows(height: rows, cap: cap)
        #expect(result.hostHeight == cap, "rows \(rows): reported \(result.hostHeight)")
        #expect(result.scrollViews.count == 1, "rows \(rows): \(result.scrollViews.count) scroll views")
        #expect(result.scrollViews.allSatisfy { $0.frame.height <= cap }, "rows \(rows): scroll view \(result.scrollViews.map(\.frame))")
    }
}

@MainActor
@Test func theLiveListScrollsOnlyWhenItsRowsPassTheMaximum() {
    _ = NSApplication.shared
    let now = Date()
    for (state, scrolls) in [(oneSessionState(now: now), false), (PopoverState.sampleBusyNight(now: now), false), (tallState(now: now), true)] {
        let list = AgentList(state: state, now: now).environment(\.staticRender, false)
        let host = NSHostingView(rootView: list)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        #expect(scrollViews(in: host).isEmpty == !scrolls, "\(state.sessions.count) sessions, scrolls \(scrolls)")
    }
}
