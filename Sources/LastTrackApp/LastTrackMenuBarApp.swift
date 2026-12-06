import LastTrackCore
import LastTrackUI
import AppKit
import SwiftUI

/// Menu-bar only (`LSUIElement` in the bundle's Info.plist). Started from main.swift, because
/// `@main` cannot live in main.swift and flags must be handled before SwiftUI starts.
struct LastTrackMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(state: delegate.store.popover, actions: delegate.store.actions)
                .id(delegate.store.languageRevision)
        } label: {
            BarLabel(state: delegate.store.popover)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the store so quit and signals reach it outside SwiftUI's view tree.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AppStore(
        dependencies: .live(dryRun: DryRun.isRequested()), countdown: CountdownPanelController(dryRun: DryRun.isRequested()))
    private var signalSources: [any DispatchSourceSignal] = []
    private let settingsWindow = PlateWindow()
    private let clockWindow = PlateWindow()
    private var wakeObserver: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.onQuit = { NSApp.terminate(nil) }
        store.onOpenSettings = { [weak self] in self?.openSettings() }
        store.onChooseClockTime = { [weak self] in self?.chooseClockTime() }
        store.onOpenPanel = { PanelOpener.open() }
        switch store.start() {
        case .started:
            installSignalHandlers()
            // A wake ends a fired shutdown's pending follow-up (it put the Mac to sleep).
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.store.systemDidWake() }
            }
        case .anotherInstanceRunning:
            // Leave immediately: the other copy owns the socket and anything it holds.
            exit(0)
        }
    }

    private func openSettings() {
        let store = store
        Task { await store.refreshNotificationAuthorization() }
        settingsWindow.show(
            title: L10n.current.settingsWindowTitle, size: NSSize(width: SettingsView.width, height: 680), resizable: true
        ) {
            SettingsRoot(store: store)
        }
    }

    private func chooseClockTime() {
        let store = store
        let window = clockWindow
        window.show(title: L10n.current.manualHoldClockPrompt, size: NSSize(width: ClockChooserView.width, height: 0)) {
            ClockChooserView(
                initial: Date().addingTimeInterval(3600), topInset: SettingsView.titleBand,
                onStart: { span in
                    store.perform(.startManualHold(span))
                    window.close()
                },
                onCancel: { window.close() })
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
    }

    /// SIGTERM comes from launchd (logout, `launchctl bootout`) and from `kill`; SIGINT and SIGHUP
    /// from a terminal. Each one resets SleepDisabled before the process goes.
    private func installSignalHandlers() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.store.dependencies.log.log("signal \(number): stopping")
                    self?.store.stop()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
