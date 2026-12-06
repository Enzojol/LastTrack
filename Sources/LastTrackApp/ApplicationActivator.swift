import AppKit
import LastTrackCore
import Darwin
import Foundation

/// Brings a session's application to the front (F8): walks up the parent processes from the
/// session's pid to the first regular application (a terminal, an editor) and activates it. Needs
/// no permission: the process table and `NSRunningApplication` are open to the same user. Does
/// nothing when no such application exists (a session under tmux, started by launchd).
struct SystemApplicationActivator: ApplicationActivating {
    func activateApplication(owning pid: Int32) -> Bool {
        guard let owner = Self.owningApplicationPID(
            from: pid, parent: Self.parentPID(of:),
            isRegularApplication: { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular })
        else { return false }
        guard let app = NSRunningApplication(processIdentifier: owner) else { return false }
        if Thread.isMainThread {
            // macOS 14 activates cooperatively: the frontmost app (this one, its panel was clicked)
            // hands over first.
            MainActor.assumeIsolated { NSApp.yieldActivation(to: app) }
        }
        return app.activate()
    }

    /// The first process at or above `pid` that is a regular application, following `parent`;
    /// nil when the walk reaches launchd, loops or goes deeper than `maxDepth`.
    static func owningApplicationPID(
        from pid: Int32, parent: (Int32) -> Int32?, isRegularApplication: (Int32) -> Bool, maxDepth: Int = 64
    ) -> Int32? {
        var current = pid
        var seen = Set<Int32>()
        for _ in 0..<maxDepth {
            guard current > 1, seen.insert(current).inserted else { return nil }
            if isRegularApplication(current) { return current }
            guard let next = parent(current) else { return nil }
            current = next
        }
        return nil
    }

    /// The parent pid from the kernel's process table (`sysctl`, no subprocess, no privilege).
    static func parentPID(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
