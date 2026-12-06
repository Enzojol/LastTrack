import AppKit
import LastTrackCore
import LastTrackScan
import Foundation

/// Brings a session's application to the front (F8): walks up the parent processes from the
/// session's pid to the first regular application (a terminal, an editor) and activates it. Needs
/// no permission: the process table and `NSRunningApplication` are open to the same user. Does
/// nothing when no such application exists (a session under tmux, started by launchd).
struct SystemApplicationActivator: ApplicationActivating {
    func activateApplication(owning pid: Int32) -> Bool {
        let inspector = SystemProcessInspector()
        guard let owner = ProcessAncestry.owner(
            of: pid, parent: inspector.parentPID(pid:),
            isApplication: { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular }),
            let app = NSRunningApplication(processIdentifier: owner)
        else { return false }
        if Thread.isMainThread {
            // macOS 14 activates cooperatively: the frontmost app (this one, its panel was clicked)
            // hands over first.
            MainActor.assumeIsolated { NSApp.yieldActivation(to: app) }
        }
        return app.activate()
    }
}
