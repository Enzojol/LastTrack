import LastTrackCore
import LastTrackUI
import AppKit
import SwiftUI

/// Shows and hides the shutdown countdown. The store syncs it to the policy state after every
/// tick; tests swap in a recorder.
@MainActor
protocol CountdownPresenting: AnyObject {
    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void)
    /// After the shutdown fired: the follow-up puts the Mac to sleep at `sleepAt` if it is still on.
    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void)
    func hide()
    var isVisible: Bool { get }
}

/// The app's own floating window, centred, above other windows and on every Space. Notifications
/// are not an option: they are refused for an ad hoc signed app on this Mac.
@MainActor
final class CountdownPanelController: CountdownPresenting {
    /// A dry run plays no sound and labels the panel "simulation".
    let dryRun: Bool
    private var panel: NSPanel?
    private var endsAt: Date?
    private var pending = false
    private var bellTask: Task<Void, Never>?

    var isVisible: Bool { panel?.isVisible ?? false }

    init(dryRun: Bool) {
        self.dryRun = dryRun
    }

    func show(endsAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        present(endsAt: endsAt, pending: false, onCancel: onCancel)
    }

    func showPending(sleepAt: Date, onCancel: @escaping @MainActor @Sendable () -> Void) {
        present(endsAt: sleepAt, pending: true, onCancel: onCancel)
    }

    private func present(endsAt: Date, pending: Bool, onCancel: @escaping @MainActor @Sendable () -> Void) {
        if isVisible, self.endsAt == endsAt, self.pending == pending { return }
        self.endsAt = endsAt
        self.pending = pending
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(
            rootView: TickingCountdown(endsAt: endsAt, simulation: dryRun, pending: pending, onCancel: onCancel))
        panel.setContentSize(panel.contentView?.fittingSize ?? NSSize(width: 320, height: 300))
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        if !dryRun, !pending { ring(endsAt: endsAt) }
    }

    func hide() {
        bellTask?.cancel()
        bellTask = nil
        endsAt = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func makePanel() -> NSPanel {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 300),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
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

/// Borderless panels refuse key status by default; Return must reach the "Annuler" button.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The panel counts down every second on its own, between the store's 2 s ticks.
private struct TickingCountdown: View {
    let endsAt: Date
    let simulation: Bool
    let pending: Bool
    let onCancel: @MainActor @Sendable () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            CountdownPanelView(
                secondsLeft: max(0, Int(endsAt.timeIntervalSince(context.date).rounded(.up))),
                simulation: simulation, pending: pending, onCancel: onCancel)
        }
    }
}
