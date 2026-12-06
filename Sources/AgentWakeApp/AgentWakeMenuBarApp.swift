import AgentWakeCore
import AgentWakeUI
import SwiftUI

/// Menu-bar only (`LSUIElement` in the bundle's Info.plist). Started from main.swift, because
/// `@main` cannot live in main.swift and flags must be handled before SwiftUI starts.
///
/// Owner of AgentWakeApp must add the countdown panel (an always-on-top `NSPanel` hosting
/// `CountdownPanelView`, centred, shown while `store.popover.countdownSecondsLeft` is set) and
/// call `store.start()` once at launch.
struct AgentWakeMenuBarApp: App {
    @State private var store = AppStore(dependencies: .live(dryRun: DryRun.isRequested()))

    var body: some Scene {
        MenuBarExtra {
            PopoverView(state: store.popover, actions: store.actions)
        } label: {
            BarLabel(state: store.popover.bar)
        }
        .menuBarExtraStyle(.window)
    }
}
