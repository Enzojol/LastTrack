import LastTrackCore
import Darwin
import Foundation

/// Kernel queries about one process: start time and argv. No subprocess.
public enum ProcessTable {
    /// Kernel start time in seconds since 1970, nil when the process does not exist.
    public static func startTime(pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        guard time.tv_sec > 0 else { return nil }
        return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }

    /// argv from `KERN_PROCARGS2`, nil for a process that is gone or a zombie.
    public static func arguments(pid: Int32) -> [String]? {
        guard pid > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: argumentsMax)
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        let status = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
        guard status == 0, size > MemoryLayout<Int32>.size else { return nil }
        return buffer.withUnsafeBytes { raw -> [String]? in
            let bytes = UnsafeRawBufferPointer(rebasing: raw.prefix(size))
            let argc = Int(bytes.loadUnaligned(as: Int32.self))
            guard argc > 0 else { return nil }
            var index = MemoryLayout<Int32>.size
            while index < size, bytes[index] != 0 { index += 1 }
            while index < size, bytes[index] == 0 { index += 1 }
            var result: [String] = []
            while index < size, result.count < argc {
                let begin = index
                while index < size, bytes[index] != 0 { index += 1 }
                result.append(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[begin..<index]), as: UTF8.self))
                index += 1
            }
            return result.isEmpty ? nil : result
        }
    }

    /// Alive (`kill(pid, 0)`), its argv names `name` (the `$0` Last Track gives its helper
    /// shells), and, when given, it started at `startTime` (to the second). Guards against pid reuse.
    public static func isRunning(pid: Int32, named name: String, startTime expected: Double? = nil) -> Bool {
        guard pid > 0, kill(pid, 0) == 0 || errno == EPERM else { return false }
        guard let arguments = arguments(pid: pid), arguments.contains(name) else { return false }
        guard let expected else { return true }
        guard let actual = startTime(pid: pid) else { return false }
        return abs(actual - expected) < 1
    }

    private static let argumentsMax: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0, value > 0 else { return 1 << 20 }
        return Int(value)
    }()
}

/// Production `HelperProcessControlling`: verifies through `ProcessTable` before any signal.
public struct SystemHelperProcesses: HelperProcessControlling {
    public init() {}

    public func startTime(pid: Int32) -> Double? { ProcessTable.startTime(pid: pid) }

    public func isRunning(_ helper: HelperProcess, named name: String) -> Bool {
        ProcessTable.isRunning(pid: helper.pid, named: name, startTime: helper.startTime)
    }

    public func terminate(_ helper: HelperProcess, named name: String) -> Bool {
        guard isRunning(helper, named: name) else { return false }
        return kill(helper.pid, SIGTERM) == 0
    }
}
