import AgentWakeCore
import CoreServices
import Foundation

/// The graceful shutdown request and its permission probe. Injected so tests never build, let
/// alone send, a real Apple event.
public protocol ShutdownAppleEventSending: Sendable {
    /// Must never prompt.
    func permission() -> AppleEventPermission
    func sendShutdown() throws
}

public struct AppleEventSendError: Error, Equatable, Sendable {
    public var code: Int
    public init(code: Int) { self.code = code }
}

/// `kAEShutDown` to loginwindow, addressed as the system process `{0, kSystemProcess}` (QA1134).
/// Apps may still refuse (unsaved documents), hence the fallback tier.
public struct LoginwindowShutdownEvent: ShutdownAppleEventSending {
    public init() {}

    /// TCC keys consent by bundle id, so that target is asked first; the PSN form the event is
    /// actually sent to is the fallback. `askUserIfNeeded` is false: this never shows a dialog.
    public func permission() -> AppleEventPermission {
        let targets = [NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow"), Self.systemProcessTarget()]
        for target in targets {
            guard let desc = target?.aeDesc else { continue }
            let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(kCoreEventClass), AEEventID(kAEShutDown), false)
            let answer = Self.permission(forStatus: status)
            if answer != .unknown { return answer }
        }
        return .unknown
    }

    /// Same targets as `permission()`, with `askUserIfNeeded` true: the one call that may show the
    /// Automation dialog. Blocks while it is open.
    func requestConsent() -> AppleEventPermission {
        let targets = [NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow"), Self.systemProcessTarget()]
        for target in targets {
            guard let desc = target?.aeDesc else { continue }
            let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(kCoreEventClass), AEEventID(kAEShutDown), true)
            let answer = Self.permission(forStatus: status)
            if answer != .unknown { return answer }
        }
        return .unknown
    }

    public static func permission(forStatus status: OSStatus) -> AppleEventPermission {
        switch Int(status) {
        case Int(noErr): .granted
        case Int(errAEEventNotPermitted): .denied
        case Int(errAEEventWouldRequireUserConsent): .wouldPrompt
        default: .unknown
        }
    }

    public func sendShutdown() throws {
        guard let target = Self.systemProcessTarget() else { throw AppleEventSendError(code: Int(paramErr)) }
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEShutDown),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        do {
            _ = try event.sendEvent(options: [.noReply], timeout: 10)
        } catch let error as NSError {
            throw AppleEventSendError(code: error.code)
        }
    }

    /// `kSystemProcess` from HIServices Processes.h, which CoreServices does not import.
    private static let kSystemProcess: UInt32 = 1

    private static func systemProcessTarget() -> NSAppleEventDescriptor? {
        var psn = ProcessSerialNumber(highLongOfPSN: 0, lowLongOfPSN: Self.kSystemProcess)
        return withUnsafeBytes(of: &psn) { bytes in
            NSAppleEventDescriptor(descriptorType: DescType(typeProcessSerialNumber), bytes: bytes.baseAddress, length: bytes.count)
        }
    }
}

/// The real consent request on the loginwindow targets.
public struct LoginwindowAutomationConsent: AutomationConsentRequesting {
    public init() {}
    public func requestConsent() -> AppleEventPermission { LoginwindowShutdownEvent().requestConsent() }
}

/// Dry run: logs the call and asks nothing.
public struct DryRunAutomationConsent: AutomationConsentRequesting {
    public let log: any EventLogging
    public init(log: any EventLogging) { self.log = log }
    public func requestConsent() -> AppleEventPermission {
        log.log("dry-run: would ask for the Automation consent (loginwindow, kAEShutDown)")
        return .unknown
    }
}
