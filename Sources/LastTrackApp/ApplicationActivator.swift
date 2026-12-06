import LastTrackCore
import Foundation

/// Brings a session's application to the front (F8). Not written yet: the app lane fills it
/// (walk up the parent pids to the first regular application with `NSRunningApplication`, then
/// activate it; no permission needed). Until then a click does nothing.
struct SystemApplicationActivator: ApplicationActivating {
    func activateApplication(owning pid: Int32) -> Bool { false }
}
