import LastTrackCore
import Foundation
import CoreGraphics
import IOKit
import IOKit.ps

public struct BatteryReading: Equatable, Sendable {
    public var onBattery: Bool
    public var percent: Int?

    public init(onBattery: Bool, percent: Int?) {
        self.onBattery = onBattery
        self.percent = percent
    }
}

/// Read-only system state, none of it needs root. nil means "could not read".
public protocol PowerProbing: Sendable {
    func sleepDisabled() -> Bool?
    func lidClosed() -> Bool?
    func battery() -> BatteryReading?
    func thermal() -> ThermalLevel
    /// This Mac is known to have an internal battery, whether or not it can be read right now.
    func batteryPresent() -> Bool
    /// A display other than the built-in one is online; nil when it cannot be read.
    func externalDisplayConnected() -> Bool?
}

extension PowerProbing {
    /// A probe that does not say has no battery: a desktop never reads as unreadable.
    public func batteryPresent() -> Bool { false }

    /// A probe that does not say sees no external display: a closing lid then locks (the safer side).
    public func externalDisplayConnected() -> Bool? { nil }

    /// Missing values fall back to `PowerReadings.unknown`. `batteryUnreadable` is set when a
    /// battery is known to exist but neither source nor charge could be read, and when the Mac runs
    /// on battery without a charge.
    public func readings() -> PowerReadings {
        var readings = PowerReadings.unknown
        if let value = sleepDisabled() { readings.sleepDisabled = value }
        if let value = lidClosed() { readings.lidClosed = value }
        let battery = battery()
        if let battery {
            readings.onBattery = battery.onBattery
            readings.batteryPercent = battery.percent
        }
        if readings.batteryPercent == nil {
            readings.batteryUnreadable = readings.onBattery || batteryPresent()
        }
        readings.thermal = thermal()
        readings.externalDisplayConnected = externalDisplayConnected() ?? false
        return readings
    }
}

/// IORegistry `IOPMrootDomain`, IOPS and `ProcessInfo.thermalState`.
public struct IOKitPowerProbe: PowerProbing {
    public init() {}

    /// Set once an internal battery has been listed by IOPS, so a later failed read is not taken
    /// for a desktop.
    private static let sawInternalBattery = Locked(false)

    /// An `AppleSmartBattery` service in the IORegistry, or an internal battery seen earlier.
    public func batteryPresent() -> Bool {
        if Self.sawInternalBattery.withLock({ $0 }) { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return false }
        IOObjectRelease(service)
        return true
    }

    public func sleepDisabled() -> Bool? { rootDomainBool("SleepDisabled") }

    public func lidClosed() -> Bool? { rootDomainBool("AppleClamshellState") }

    public func battery() -> BatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let onBattery = providing == kIOPSBatteryPowerValue
        var percent: Int?
        if let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard
                    let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                    description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
                else { continue }
                Self.sawInternalBattery.withLock { $0 = true }
                guard
                    let current = description[kIOPSCurrentCapacityKey] as? Int,
                    let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
                else { continue }
                percent = Int((Double(current) * 100 / Double(max)).rounded())
                break
            }
        }
        return BatteryReading(onBattery: onBattery, percent: percent)
    }

    public func thermal() -> ThermalLevel { ThermalLevel(ProcessInfo.processInfo.thermalState) }

    /// CoreGraphics' online display list (no privilege, no prompt): any display that is not the
    /// built-in panel. With the lid closed on an external display the built-in one is offline.
    public func externalDisplayConnected() -> Bool? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
        guard count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    private func rootDomainBool(_ key: String) -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }
}

/// Live readings with a fixed privilege answer, for the dry-run app: it must show real battery and
/// lid values but may not run `sudo -n -l`.
public struct ProbePowerReader: PowerReading {
    public let probe: any PowerProbing
    public let privilege: PrivilegeStatus

    public init(probe: any PowerProbing = IOKitPowerProbe(), privilege: PrivilegeStatus) {
        self.probe = probe
        self.privilege = privilege
    }

    public func readings() -> PowerReadings { probe.readings() }
    public func privilegeStatus() -> PrivilegeStatus { privilege }
}
