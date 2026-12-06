import AgentWakeCore
import Darwin
import Foundation
import Synchronization

/// Production `ProcessInspecting`, built on `kill(2)`, `sysctl(3)` and libproc. No subprocess.
///
/// - `isAlive`: `kill(pid, 0) == 0 || errno == EPERM`.
/// - `isClaude`: alive, and either the session's `procStart` names the kernel's start second, or
///   the binary looks like Claude Code (process name `claude`, an executable
///   under `claude/versions/` or a desktop-bundled `claude-code/`, or an npm `@anthropic-ai/claude-code`
///   entry point), and when `procStart` is given it names the same start second as the kernel's
///   record (pid-reuse guard). Claude Code writes `procStart` as `ps -o lstart=` output in UTC and
///   the C locale; local time is accepted too. A `procStart` that cannot be parsed is not held
///   against the process.
/// - `isStopped`: the kernel's `p_stat` is `SSTOP` (4), as after SIGSTOP or ^Z.
/// - `cpuTime`: `proc_pid_rusage` user + system time, converted from Mach time units to seconds.
/// - `listProcesses`: every process of the current user with pid and parent pid (one
///   `KERN_PROC_UID` sysctl); argv (`KERN_PROCARGS2`, one sysctl per process) only for the given
///   roots and their descendants, every other process under its short name. When argv is
///   unreadable the process is still listed under its short name, so parent chains stay intact
///   for the shell count.
public struct SystemProcessInspector: ProcessInspecting {
    public init() {}

    public func isAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// `SSTOP` in `<sys/proc.h>`.
    static let stoppedState: Int8 = 4

    public func isStopped(pid: Int32) -> Bool {
        guard pid > 0, let info = Self.kernelInfo(pid: pid) else { return false }
        return info.state == Self.stoppedState
    }

    public func cpuTime(pid: Int32) -> TimeInterval? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) }
        }
        guard status == 0 else { return nil }
        let ticks = Double(info.ri_user_time) + Double(info.ri_system_time)
        return ticks * Self.machTimeScale / 1_000_000_000
    }

    /// Nanoseconds per Mach time unit: 1 on Intel, 125/3 on Apple silicon, where rusage times
    /// are in Mach units.
    private static let machTimeScale: Double = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return 1 }
        return Double(timebase.numer) / Double(timebase.denom)
    }()

    public func isClaude(pid: Int32, procStart: String?) -> Bool {
        guard isAlive(pid: pid), let info = Self.kernelInfo(pid: pid) else { return false }
        let startMatch = procStart.flatMap { procStart in
            info.start.flatMap { Self.startTimeMatches(procStart: procStart, start: $0) }
        }
        return Self.decide(
            startMatch: startMatch,
            looksLikeClaude: Self.looksLikeClaude(
                name: info.name,
                executablePath: Self.executablePath(pid: pid),
                arguments: { Self.arguments(pid: pid) }))
    }

    /// A session file whose `procStart` names this process's start second is believed even when
    /// the binary is not recognised (a new install path). Otherwise the binary must look like
    /// Claude Code, and a start time that parses must not contradict it (stale file, reused pid).
    static func decide(startMatch: Bool?, looksLikeClaude: Bool) -> Bool {
        if startMatch == true { return true }
        return looksLikeClaude && startMatch != false
    }

    public func listProcesses(argumentsUnder roots: Set<Int32>) -> [ProcessEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // The table can grow between the two calls.
        size += 32 * MemoryLayout<kinfo_proc>.stride
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, UInt32(mib.count), &table, &size, nil, 0) == 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride

        var entries: [ProcessEntry] = []
        entries.reserveCapacity(count)
        for info in table.prefix(count) {
            let pid = info.kp_proc.p_pid
            guard pid > 0 else { continue }
            entries.append(ProcessEntry(pid: pid, parentPID: info.kp_eproc.e_ppid, commandLine: Self.name(of: info)))
        }
        let wanted = ProcessEntry.subtrees(of: roots, in: entries)
        guard !wanted.isEmpty else { return entries }
        var buffer = [UInt8](repeating: 0, count: Self.argumentsMax)
        for index in entries.indices where wanted.contains(entries[index].pid) {
            if let arguments = Self.arguments(pid: entries[index].pid, buffer: &buffer) {
                entries[index].commandLine = arguments.joined(separator: " ")
            }
        }
        return entries
    }

    // MARK: Decisions (pure, tested)

    static func looksLikeClaude(name: String, executablePath: String?, arguments: () -> [String]?) -> Bool {
        if name.lowercased() == "claude" { return true }
        if let path = executablePath?.lowercased() {
            if (path as NSString).lastPathComponent == "claude" { return true }
            if path.contains("/claude/versions/") || path.contains("/claude-code/") { return true }
        }
        guard let arguments = arguments(), let first = arguments.first else { return false }
        if (first as NSString).lastPathComponent.lowercased() == "claude" { return true }
        return arguments.prefix(3).contains { $0.contains("@anthropic-ai/claude-code") }
    }

    /// True or false when `procStart` parses, nil when it does not.
    static func startTimeMatches(procStart: String, start: Date) -> Bool? {
        let normalized = procStart.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        let second = start.timeIntervalSince1970.rounded(.down)
        var parsedAny = false
        for zone in [TimeZone.gmt, TimeZone.current] {
            guard let parsed = lstartDate(normalized, zone: zone) else { continue }
            parsedAny = true
            if abs(parsed.timeIntervalSince1970 - second) <= 1 { return true }
        }
        return parsedAny ? false : nil
    }

    /// One formatter per time zone, made once: building a `DateFormatter` costs more than the
    /// rest of a session's liveness check, and it ran for every session on every tick.
    private static let lstartFormatters = Mutex<[String: DateFormatter]>([:])

    private static func lstartDate(_ text: String, zone: TimeZone) -> Date? {
        lstartFormatters.withLock { formatters in
            let formatter = formatters[zone.identifier] ?? {
                let made = DateFormatter()
                made.locale = Locale(identifier: "en_US_POSIX")
                made.timeZone = zone
                made.dateFormat = "EEE MMM d HH:mm:ss yyyy"
                formatters[zone.identifier] = made
                return made
            }()
            return formatter.date(from: text)
        }
    }

    // MARK: Kernel queries

    private static let argumentsMax: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0, value > 0 else { return 1 << 20 }
        return Int(value)
    }()

    private static func kernelInfo(pid: Int32) -> (name: String, start: Date?, state: Int8)? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        let start = time.tv_sec > 0
            ? Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
            : nil
        return (name(of: info), start, info.kp_proc.p_stat)
    }

    private static func name(of info: kinfo_proc) -> String {
        withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// argv from `KERN_PROCARGS2`: argc, the exec path, padding, then argc NUL-terminated strings.
    private static func arguments(pid: Int32) -> [String]? {
        var buffer = [UInt8](repeating: 0, count: argumentsMax)
        return arguments(pid: pid, buffer: &buffer)
    }

    private static func arguments(pid: Int32, buffer: inout [UInt8]) -> [String]? {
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
            result.reserveCapacity(argc)
            while index < size, result.count < argc {
                let begin = index
                while index < size, bytes[index] != 0 { index += 1 }
                result.append(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[begin..<index]), as: UTF8.self))
                index += 1
            }
            return result.isEmpty ? nil : result
        }
    }
}
