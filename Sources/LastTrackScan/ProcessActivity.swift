import LastTrackCore
import Foundation

/// The CPU rule shared by every reader that judges work by a process tree: background shells,
/// the busy backstop, Codex's sign of life and the process-only agents. A tree is active when it
/// used more than `Tunables.shellActivityCPU` seconds within one window of
/// `Tunables.shellActivityWindow`; `lastActiveAt` is the last time that happened.
struct CPUActivity: Equatable, Sendable {
    /// Start of the current measuring window and the tree's CPU then.
    var baselineAt: Date
    var baselineCPU: TimeInterval
    var lastActiveAt: Date

    /// A tree seen for the first time counts as active now.
    init(cpu: TimeInterval, at now: Date) {
        baselineAt = now
        baselineCPU = cpu
        lastActiveAt = now
    }

    init(baselineAt: Date, baselineCPU: TimeInterval, lastActiveAt: Date) {
        self.baselineAt = baselineAt
        self.baselineCPU = baselineCPU
        self.lastActiveAt = lastActiveAt
    }

    mutating func observe(cpu: TimeInterval, at now: Date) {
        if now < baselineAt || cpu < baselineCPU {
            // The clock went back, or a descendant exited and took its CPU time with it.
            baselineAt = now
            baselineCPU = cpu
            lastActiveAt = min(lastActiveAt, now)
        } else if cpu - baselineCPU > Tunables.shellActivityCPU {
            lastActiveAt = now
            baselineAt = now
            baselineCPU = cpu
        } else if now.timeIntervalSince(baselineAt) >= Tunables.shellActivityWindow {
            baselineAt = now
            baselineCPU = cpu
        }
    }

    func isActive(at now: Date, within age: TimeInterval) -> Bool {
        now.timeIntervalSince(lastActiveAt) < age
    }
}

/// One process table per scan pass, shared by the providers: the composer hands every provider
/// of a pass the same `now`, so the table is listed once per tick however many providers ask.
/// Every command line in it is a short name (`listProcesses(argumentsUnder: [])`): the providers
/// read argv only for the few processes that need it. When `primary` listed the table at the same
/// instant (the composer was given the snapshot's `takenAt`), that table is used: its only full
/// command lines are under the live sessions, which every provider skips.
final class ProcessTableSource: Sendable {
    let processes: any ProcessInspecting
    let primary: SessionScanner?
    private let memo = Locked<(at: Date, table: [ProcessEntry], tree: ProcessTree)?>(nil)
    private let scripts = Locked<[Int32: ScriptRecognition]>([:])

    init(processes: any ProcessInspecting, primary: SessionScanner? = nil) {
        self.processes = processes
        self.primary = primary
    }

    func table(at now: Date) -> [ProcessEntry] { pass(at: now).table }

    /// Live Claude processes with an unrecognized session file in `primary`'s folder at this
    /// instant: already uncertain, so never a process-only row too.
    func primaryUnrecognized(at now: Date) -> Set<Int32> {
        guard let reading = primary?.lastUnrecognizedPIDs, reading.at == now else { return [] }
        return reading.pids
    }

    /// The table and its links, built once per pass.
    func pass(at now: Date) -> (table: [ProcessEntry], tree: ProcessTree) {
        if let cached = memo.withLock({ $0 }), cached.at == now { return (cached.table, cached.tree) }
        let table: [ProcessEntry]
        if let shared = primary?.lastProcessTable, shared.at == now {
            table = shared.table
        } else {
            table = processes.listProcesses(argumentsUnder: [])
        }
        let tree = ProcessTree(table)
        memo.withLock { $0 = (now, table, tree) }
        scripts.withLock { known in known = known.filter { tree.names[$0.key] == $0.value.host } }
        return (table, tree)
    }

    /// The tool `process` is among `names`: by its name, or for a script host by the script it
    /// runs (`ScriptForms`). A host's argv is read once per process and name list, and only the
    /// matched name is kept; every provider that asks with the same list shares the answer.
    func tool(of process: ProcessEntry, names: [String], matcher: ScriptForms.NameMatcher) -> String? {
        let name = process.commandLine
        if let match = matcher.match(name) { return match }
        guard ScriptForms.isHost(name) else { return nil }
        if let known = scripts.withLock({ $0[process.pid] }), known.host == name, known.names == names { return known.tool }
        let tool = processes.arguments(pid: process.pid).flatMap { ScriptForms.tool(arguments: $0, names: names) }
        scripts.withLock { $0[process.pid] = ScriptRecognition(host: name, names: names, tool: tool) }
        return tool
    }
}

struct ScriptRecognition: Equatable, Sendable {
    var host: String
    var names: [String]
    var tool: String?
}

/// Parent and child links of one process table.
struct ProcessTree: Sendable {
    let parent: [Int32: Int32]
    let children: [Int32: [Int32]]
    let names: [Int32: String]

    init(_ table: [ProcessEntry]) {
        var parent: [Int32: Int32] = [:]
        var names: [Int32: String] = [:]
        for process in table {
            parent[process.pid] = process.parentPID
            names[process.pid] = process.commandLine
        }
        self.parent = parent
        self.names = names
        children = ShellCounter.childrenMap(table)
    }

    /// `roots` and everything below them.
    func subtrees(of roots: Set<Int32>) -> Set<Int32> {
        guard !roots.isEmpty else { return [] }
        var found = Set<Int32>()
        var pending = Array(roots)
        while let pid = pending.popLast(), found.count < 100_000 {
            guard found.insert(pid).inserted else { continue }
            pending += children[pid] ?? []
        }
        return found
    }

    /// Ancestors nearest first, stopping before launchd. Bounded, cycles cannot loop.
    func ancestors(of pid: Int32) -> [Int32] {
        ProcessAncestry.ancestors(of: pid) { parent[$0] }
    }

    func subtreeCPU(of root: Int32, cpu: (Int32) -> TimeInterval?) -> TimeInterval? {
        ShellCounter.subtreeCPU(of: root, children: children, cpu: cpu)
    }
}
