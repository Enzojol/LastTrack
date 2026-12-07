import Foundation
import LastTrackCore
import Testing

@testable import LastTrackUI

// What may run a timeline and what a moving frame looks like. Idle cost matters for an app meant
// to sit through a night: nothing ticks while the panel is closed or nobody works.

@Test func nothingTicksWhileNobodyWorks() {
    let empty = PopoverState.sampleEmpty()
    for visible in [true, false] {
        for reduce in [true, false] {
            #expect(MotionSchedule.popoverInterval(empty, visible: visible, reduceMotion: reduce) == nil)
            #expect(MotionSchedule.levelsInterval(empty, visible: visible, reduceMotion: reduce) == nil)
            #expect(MotionSchedule.menuBarInterval(empty, reduceMotion: reduce) == nil)
        }
    }
    // Armed, lid held, or a countdown with nobody at work: still no timeline in the popover or
    // the menu bar (the countdown alert has its own, while it is on screen).
    var armed = empty
    armed.shutdown = .countdown(secondsLeft: 43)
    armed.lidAwake = .holding
    #expect(MotionSchedule.popoverInterval(armed, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.levelsInterval(armed, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.menuBarInterval(armed, reduceMotion: false) == nil)
}

@Test func theTimesTickOnceASecondWhileThePanelIsOpenAndSomeoneIsListed() {
    let busy = PopoverState.sampleBusyNight()
    #expect(MotionSchedule.tickInterval == 1)
    #expect(MotionSchedule.popoverInterval(busy, visible: true, reduceMotion: false) == MotionSchedule.tickInterval)
    // A time that counts is information, not motion: Reduce Motion leaves it ticking.
    #expect(MotionSchedule.popoverInterval(busy, visible: true, reduceMotion: true) == MotionSchedule.tickInterval)
    #expect(MotionSchedule.popoverInterval(busy, visible: false, reduceMotion: false) == nil)

    // Someone waiting for you, nobody at work: the times tick, the bars stay still.
    var waiting = PopoverState.sampleEmpty()
    waiting.waiting = [.init(id: "w", name: "API client", since: Date() - 60)]
    #expect(MotionSchedule.popoverInterval(waiting, visible: true, reduceMotion: false) == MotionSchedule.tickInterval)
    #expect(MotionSchedule.levelsInterval(waiting, visible: true, reduceMotion: false) == nil)
}

@Test func theBarsStepSevenTimesASecondOnlyWhileAgentsWorkAndMotionIsAllowed() {
    let busy = PopoverState.sampleBusyNight()
    #expect(MotionSchedule.levelsInterval(busy, visible: true, reduceMotion: false) == MotionSchedule.levelsStep)
    #expect(MotionSchedule.levelsStep == 1.0 / 7)
    #expect(MotionSchedule.levelsInterval(busy, visible: true, reduceMotion: true) == nil)
    #expect(MotionSchedule.levelsInterval(busy, visible: false, reduceMotion: false) == nil)
}

@Test func theMenuBarGlyphMovesAtMostOnceASecondAndNotWithReduceMotion() {
    let busy = PopoverState.sampleBusyNight()
    let glyph = MotionSchedule.menuBarInterval(busy, reduceMotion: false)
    #expect(glyph != nil && glyph! >= 1)
    #expect(MotionSchedule.menuBarInterval(busy, reduceMotion: true) == nil)
}

@Test func aFrameIsAFunctionOfTheClock() {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000.3)
    #expect(Motion.levels(count: 5, now: now) == Motion.levels(count: 5, now: now))
    let frames = (0..<14).map { Motion.levels(count: 5, now: now + Double($0) / 7) }
    #expect(Set(frames.map { $0.description }).count > 7)  // it moves
    #expect(frames.allSatisfy { $0.allSatisfy { (1...8).contains($0) } })
    // Within one seventh of a second the bars hold still.
    let step = (now.timeIntervalSinceReferenceDate * 7).rounded(.down) / 7
    let start = Date(timeIntervalSinceReferenceDate: step)
    #expect(Motion.levels(count: 5, now: start + 0.01) == Motion.levels(count: 5, now: start + 0.13))
}

/// The two instants the frame test renders, half a second apart: no rendering is needed to know
/// that the moving bars differ between them.
@MainActor
@Test func theLevelsDifferBetweenTheTwoInstantsTheFrameTestRenders() {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let count = ActivityBars.count
    #expect(Motion.levels(count: count, now: start + 0.6) != Motion.levels(count: count, now: start + 1.1))
    #expect(Motion.levels(count: count, now: start + 0.6) == Motion.levels(count: count, now: start + 0.6))
}

@MainActor
@Test func theStillPoseFitsTheBarsAndTheLevelRange() {
    #expect(Motion.stillLevels.count >= ActivityBars.count)
    #expect(Motion.stillLevels.allSatisfy { (1...8).contains($0) })
}

@Test func theCountdownBarEmptiesWithTheSeconds() {
    #expect(Motion.countdownFraction(secondsLeft: 60) == 1)
    #expect(Motion.countdownFraction(secondsLeft: 30) == 0.5)
    #expect(Motion.countdownFraction(secondsLeft: 0) == 0)
    #expect(Motion.countdownFraction(secondsLeft: 45, total: 90) == 0.5)
    // Between two whole seconds the bar is between two steps.
    #expect(Motion.countdownFraction(secondsLeft: 29.5) < Motion.countdownFraction(secondsLeft: 30))
    // Out of range stays in 0...1.
    #expect(Motion.countdownFraction(secondsLeft: 75) == 1)
    #expect(Motion.countdownFraction(secondsLeft: -2) == 0)
    #expect(Motion.countdownFraction(secondsLeft: 10, total: 0) == 0)
}

@Test func theDrainBarAimsAtTheValueDueAtTheNextTickSoItAgreesWithTheNumeral() {
    // Gliding for one tick from the numeral's value, it lands on the next numeral's value.
    #expect(CountdownPanelView.drainTarget(secondsLeft: 30, total: 60, glides: true) == 29.0 / 60)
    #expect(CountdownPanelView.drainTarget(secondsLeft: 60, total: 60, glides: true) == 59.0 / 60)
    // The last second empties the bar as the numeral reaches zero.
    #expect(CountdownPanelView.drainTarget(secondsLeft: 1, total: 60, glides: true) == 0)
    #expect(CountdownPanelView.drainTarget(secondsLeft: 0, total: 60, glides: true) == 0)
    // With Reduce Motion the bar steps with the numeral: no look ahead.
    #expect(CountdownPanelView.drainTarget(secondsLeft: 30, total: 60, glides: false) == 0.5)
    #expect(CountdownPanelView.drainTarget(secondsLeft: 1, total: 60, glides: false) == 1.0 / 60)
    #expect(CountdownPanelView.drainTarget(secondsLeft: 60, total: 60, glides: false) == 1)
}

@Test func aManualHoldAloneRunsNoTimeline() {
    var state = PopoverState.sampleEmpty()
    state.manualHold = ManualHoldDisplay(endsAt: Date() + 3600, secondsLeft: 3600)
    // The time left comes with each published state; the popover runs no timer for it.
    #expect(MotionSchedule.popoverInterval(state, visible: true, reduceMotion: false) == nil)
    #expect(MotionSchedule.menuBarInterval(state, reduceMotion: false) == nil)
}
