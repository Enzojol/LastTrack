import AppKit
import LastTrackCore
import LastTrackUI
import SwiftUI

/// A plain window whose whole content is one of the panel's plates: the title bar is transparent
/// and drawn over, so the window reads as the front panel's own, not a stock sheet.
@MainActor
final class PlateWindow {
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show(title: String, size: NSSize, resizable: Bool = false, content: () -> some View) {
        let window = window ?? make(size: size, resizable: resizable)
        self.window = window
        window.title = title
        if window.contentView == nil || !window.isVisible {
            let host = NSHostingView(rootView: content())
            window.contentView = host
            // A height of 0 asks for the content's own height.
            window.setContentSize(size.height > 0 ? size : NSSize(width: size.width, height: host.fittingSize.height))
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        window?.contentView = nil
    }

    private func make(size: NSSize, resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.minSize = NSSize(width: size.width, height: 320)
        window.maxSize = NSSize(width: size.width, height: 4000)
        return window
    }
}

/// The Settings window's root: follows the store, so a setting changed from the command line
/// shows here on the next tick, and redraws its words when the language changes.
struct SettingsRoot: View {
    let store: AppStore

    var body: some View {
        SettingsView(state: store.settingsState, actions: store.settingsActions)
            .id(store.languageRevision)
    }
}

/// Opens the menu-bar panel from code (a click on a notification). SwiftUI's `MenuBarExtra` has no
/// call for it, so this clicks the status item's own button, which is what a person does.
@MainActor
enum PanelOpener {
    static func open() {
        for window in NSApp.windows where String(describing: type(of: window)).contains("StatusBarWindow") {
            if let button = statusButton(in: window.contentView) {
                button.performClick(nil)
                return
            }
        }
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = statusButton(in: subview) { return button }
        }
        return nil
    }
}
