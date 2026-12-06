import AppKit
import SwiftUI

/// Reports whether the window holding this view is on screen, so the popover runs no timeline
/// while it is closed or hidden.
struct WindowVisibilityProbe: NSViewRepresentable {
    @Binding var onScreen: Bool

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.report = { visible in
            // Never write state during a view update.
            DispatchQueue.main.async { if onScreen != visible { onScreen = visible } }
        }
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        var report: ((Bool) -> Void)?
        private weak var observed: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            if let observed {
                center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: observed)
                center.removeObserver(self, name: NSWindow.willCloseNotification, object: observed)
            }
            observed = window
            guard let window else {
                report?(false)
                return
            }
            // Selector observers are dropped by the centre when the view goes away.
            center.addObserver(self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            center.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window)
            occlusionChanged()
        }

        @objc private func occlusionChanged() {
            guard let window else {
                report?(false)
                return
            }
            report?(window.isVisible && window.occlusionState.contains(.visible))
        }

        @objc private func windowWillClose() {
            report?(false)
        }
    }
}
