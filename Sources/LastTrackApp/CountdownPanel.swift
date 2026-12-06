import LastTrackCore
import LastTrackUI
import AppKit
import SwiftUI

/// Shows and hides the shutdown countdown. The store syncs it to the policy state after every
/// tick; tests swap in a recorder.
@MainActor
protocol CountdownPresenting: AnyObject {
    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void)
    /// The end action's countdown, worded for `kind`, with or without its sound.
    func show(endsAt: Date, kind: CountdownKind, sound: Bool, onCancel: @escaping @MainActor @Sendable () -> Void)
    /// After the shutdown fired: the follow-up puts the Mac to sleep at `sleepAt` if it is still on.
    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void)
    func hide()
    var isVisible: Bool { get }
}

extension CountdownPresenting {
    func show(endsAt: Date, kind: CountdownKind, sound: Bool, onCancel: @escaping @MainActor @Sendable () -> Void) {
        show(endsAt: endsAt, onCancel: onCancel)
    }
}

/// The app's own floating window, centred, above other windows and on every Space. Never a
/// notification: a countdown must be seen and cancellable at once, and notifications may be off or
/// refused by macOS for a build without a Developer ID.
@MainActor
final class CountdownPanelController: CountdownPresenting {
    /// A dry run plays no sound and labels the panel "simulation".
    let dryRun: Bool
    private var panel: KeyablePanel?
    private var endsAt: Date?
    private var kind: CountdownKind = .endAction(.shutdown)
    private var bellTask: Task<Void, Never>?

    var isVisible: Bool { panel?.isVisible ?? false }

    init(dryRun: Bool) {
        self.dryRun = dryRun
    }

    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        present(endsAt: endsAt, kind: .endAction(.shutdown), sound: true, onCancel: onCancel)
    }

    func show(endsAt: Date, kind: CountdownKind, sound: Bool, onCancel: @escaping @MainActor @Sendable () -> Void) {
        present(endsAt: endsAt, kind: kind, sound: sound, onCancel: onCancel)
    }

    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        present(endsAt: sleepAt, kind: .pendingSleep, sound: false, onCancel: onCancel)
    }

    private func present(
        endsAt: Date, kind: CountdownKind, sound: Bool, onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        if isVisible, self.endsAt == endsAt, self.kind == kind { return }
        self.endsAt = endsAt
        self.kind = kind
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.onCancel = onCancel
        let host = NSHostingView(
            rootView: TickingCountdown(endsAt: endsAt, simulation: dryRun, kind: kind, onCancel: onCancel))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        // `Settings.countdownSound`; a dry run and the follow-up never ring.
        if !dryRun, sound, kind != .pendingSleep { ring(endsAt: endsAt) }
    }

    func hide() {
        bellTask?.cancel()
        bellTask = nil
        endsAt = nil
        panel?.orderOut(nil)
        panel?.onCancel = nil
        panel?.contentView = nil
    }

    private func makePanel() -> KeyablePanel {
        let width = CountdownPanelView.width
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: width),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The alert draws its own shadow inside its transparent margin: the window's shadow, on a
        // clear borderless window, is a hairline box around the whole frame.
        panel.hasShadow = false
        // The alert is always dark, so its glass and its controls are too.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    /// One chime when the panel appears, a softer one for each of the last five seconds.
    private func ring(endsAt: Date) {
        bellTask?.cancel()
        NSSound(named: "Submarine")?.play()
        bellTask = Task { @MainActor in
            while !Task.isCancelled {
                let left = endsAt.timeIntervalSinceNow
                guard left > 0 else { return }
                if left <= 5.5 { NSSound(named: "Tink")?.play() }
                let fraction = left - left.rounded(.down)
                try? await Task.sleep(for: .seconds(fraction > 0.05 ? fraction : 1))
            }
        }
    }
}

/// Borderless panels refuse key status by default; Return must reach the Cancel button, and the
/// prominent button keeps its orange only in a key window. Escape cancels as well.
private final class KeyablePanel: NSPanel {
    var onCancel: (@MainActor @Sendable () -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// The panel counts down on its own, between the store's 2 s ticks. It redraws once a second, on
/// the second boundaries of `endsAt`, so the number changes as the second goes. It exists only
/// while a countdown is on screen.
private struct TickingCountdown: View {
    let endsAt: Date
    let simulation: Bool
    let kind: CountdownKind
    let onCancel: @MainActor @Sendable () -> Void

    /// A moment already past that lies a whole number of seconds before `endsAt`, so the ticks fall
    /// on the boundaries of the seconds left.
    private var firstTick: Date {
        endsAt.addingTimeInterval(-max(1, endsAt.timeIntervalSinceNow.rounded(.up)))
    }

    var body: some View {
        TimelineView(.periodic(from: firstTick, by: MotionSchedule.tickInterval)) { context in
            let left = max(0, endsAt.timeIntervalSince(context.date))
            // A tick lands on a whole number of seconds; the tolerance keeps rounding noise from
            // showing the second before.
            let shown = Int((left - 0.001).rounded(.up))
            CountdownPanelView(
                secondsLeft: shown, simulation: simulation, kind: kind,
                sinceChange: Double(shown) - left, onCancel: onCancel)
        }
    }
}
