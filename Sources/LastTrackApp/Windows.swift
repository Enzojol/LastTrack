import AppKit
import LastTrackCore
import LastTrackUI
import SwiftUI

/// A standard titled window with a normal title bar, holding one SwiftUI view: the Settings window
/// and the clock chooser. It is made once and shown again on the next call.
@MainActor
final class TitledWindow {
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    /// Shows the window with `content`. A `size.height` of 0 asks for the content's own height;
    /// any other height is cut to fit the screen.
    func show(title: String, size: NSSize, resizable: Bool = false, content: () -> some View) {
        let window = window ?? make(size: size, resizable: resizable)
        self.window = window
        window.title = title
        if window.contentView == nil || !window.isVisible {
            let host = NSHostingView(rootView: content())
            window.contentView = host
            let height = size.height > 0 ? min(size.height, Self.roomOnScreen) : host.fittingSize.height
            window.setContentSize(NSSize(width: size.width, height: height))
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        window?.contentView = nil
    }

    /// The height a window may take on the main screen, leaving room for the menu bar and title bar.
    private static var roomOnScreen: CGFloat {
        (NSScreen.main?.visibleFrame.height ?? 800) - 60
    }

    private func make(size: NSSize, resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        if resizable {
            window.minSize = NSSize(width: size.width, height: 320)
            window.maxSize = NSSize(width: size.width, height: NSScreen.main?.visibleFrame.height ?? 4000)
        }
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
