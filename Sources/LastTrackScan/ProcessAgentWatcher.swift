import LastTrackCore
import Foundation

/// Agents watched by their process only (F6): the command-line tools in
/// `ProcessOnlyAgents.builtInNames`, the owner's `customAgentNames`, and the two tools that have
/// their own reader when that reader did not take a process (a `codex` whose files cannot be read,
/// a `claude` with no session file).
///
/// Rules:
/// - A process matches by its name (the kernel's short name, which is cut at 16 characters, so a
///   longer name matches on its first 16), or, for a script host (`node`, `bun`, `deno`, `python`),
///   by the script it runs, in the forms the tools install: an entry point named after the tool in
///   a `bin` folder (`.../bin/gemini`, `~/.local/bin/aider`), the package it lives in
///   (`node_modules/@google/gemini-cli/...`), a script named after the tool inside a package
///   folder (`node_modules` or `site-packages`), or `python -m` with the tool's own module
///   (`aider`, `aider.main`). An ordinary script that happens to be called `claude.py` or
///   `gemini.js` is not an agent. Script hosts' argv is read once per process and only the matched
///   name is kept, never the arguments.
/// - Processes claimed by the scan or an earlier provider, and everything below them, are skipped,
///   as are the Claude processes whose session file the default folder's scan could not read
///   (already uncertain).
/// - A match below another match of the same tool is its helper or its native child: one row, for
///   the topmost.
/// - Each row: the tool's name, the time since its process started, its working folder. It is busy
///   while its process tree is active by the shared CPU rule (more than
///   `Tunables.shellActivityCPU` within `Tunables.shellActivityWindow`), idle after `quietAfter`
///   without, and unknown (uncertain) when its CPU cannot be read. A process seen for the first
///   time counts as active. Never waiting.
/// - An empty process table is a blind scan.
public final class ProcessAgentWatcher: AgentProviding {
    let table: ProcessTableSource
    let quietAfter: TimeInterval
    private let state = Locked(WatcherState())

    public convenience init(processes: any ProcessInspecting) {
        self.init(table: ProcessTableSource(processes: processes))
    }

    init(table: ProcessTableSource, quietAfter: TimeInterval = Tunables.processAgentQuietAge) {
        self.table = table
        self.quietAfter = quietAfter
    }

    var processes: any ProcessInspecting { table.processes }

    /// The tools that have their own reader, watched here when it did not take a process.
    static let fallbackNames = ["codex", "claude"]

    public func scan(_ context: AgentScanContext) -> AgentProviderResult {
        let now = context.now
        let (entries, tree) = table.pass(at: now)
        guard !entries.isEmpty else { return AgentProviderResult(failed: true) }
        return state.withLock { state in
            state.seen.removeAll(keepingCapacity: true)
            defer {
                state.activity = state.activity.filter { state.seen.contains($0.key) }
                state.scripts = state.scripts.filter { state.seen.contains("script:\($0.key)") }
                state.info = state.info.filter { state.seen.contains($0.key) }
            }
            return scan(entries: entries, tree: tree, context: context, state: &state)
        }
    }

    private func scan(
        entries: [ProcessEntry], tree: ProcessTree, context: AgentScanContext, state: inout WatcherState
    ) -> AgentProviderResult {
        let now = context.now
        let excluded = tree.subtrees(of: context.claimedPIDs.union(table.primaryUnrecognized(at: now)))
        let watched = ProcessOnlyAgents.names(context.settings)
        let names = watched + Self.fallbackNames.filter { !watched.contains($0) }
        let matcher = ScriptForms.NameMatcher(names)

        var tools: [Int32: String] = [:]
        for process in entries where !excluded.contains(process.pid) {
            if let tool = tool(of: process, names: names, matcher: matcher, state: &state) { tools[process.pid] = tool }
        }

        var result = AgentProviderResult()
        for (pid, tool) in tools.sorted(by: { $0.key < $1.key }) {
            // A helper or the native child of a launcher of the same tool: folded into the topmost.
            if tree.ancestors(of: pid).contains(where: { tools[$0] == tool }) { continue }
            let key = "\(pid):\(tool)"
            state.seen.insert(key)
            let known = state.info[key] ?? ProcessInfoEntry(
                start: processes.startTime(pid: pid), cwd: processes.workingDirectory(pid: pid), firstSeen: now)
            state.info[key] = known

            let status: SessionStatus
            if let cpu = tree.subtreeCPU(of: pid, cpu: processes.cpuTime(pid:)) {
                var record = state.activity[key] ?? CPUActivity(cpu: cpu, at: now)
                record.observe(cpu: cpu, at: now)
                state.activity[key] = record
                status = record.isActive(at: now, within: quietAfter) ? .busy : .idle
            } else {
                status = .unknown
            }
            let cwd = known.cwd ?? ""
            result.sessions.append(AgentSession(
                id: ProcessOnlyAgents.sessionID(pid: pid),
                pid: pid,
                name: tool,
                status: status,
                since: known.start ?? known.firstSeen,
                cwd: cwd,
                kind: Self.kind(of: tool),
                source: .process))
            result.claimedPIDs.formUnion(tree.subtrees(of: [pid]))
        }
        result.sessions.sort { ($0.since, $0.pid) < ($1.since, $1.pid) }
        return result
    }

    static func kind(of tool: String) -> AgentKind {
        switch tool {
        case "codex": .codex
        case "claude": .claudeCode
        default: .other
        }
    }

    private func tool(
        of process: ProcessEntry, names: [String], matcher: ScriptForms.NameMatcher, state: inout WatcherState
    ) -> String? {
        let name = process.commandLine
        if let match = matcher.match(name) { return match }
        guard ScriptForms.isHost(name) else { return nil }
        let key = "\(process.pid):\(name)"
        state.seen.insert("script:\(key)")
        if let cached = state.scripts[key], cached.names == names { return cached.tool }
        let tool = processes.arguments(pid: process.pid).flatMap { ScriptForms.tool(arguments: $0, names: names) }
        state.scripts[key] = ScriptMatch(names: names, tool: tool)
        return tool
    }
}

/// How agent tools show up in the process table. Pure, tested.
enum ScriptForms {
    /// The kernel keeps the first 16 characters of a process name.
    static let shortNameLength = 16

    private static let hosts: Set<String> = ["node", "bun", "deno", "python", "python3", "Python"]

    /// Interpreters that run agent tools written as scripts. Called for every process of every
    /// pass, so the common answer (no) costs one set lookup and one prefix test.
    static func isHost(_ name: String) -> Bool {
        if hosts.contains(name) { return true }
        // python3.12
        guard name.hasPrefix("python3.") else { return false }
        let minor = name.dropFirst("python3.".count)
        return !minor.isEmpty && minor.allSatisfy(\.isNumber)
    }

    /// `name` (a kernel short name) is one of `names`, exactly, or on the first 16 characters of a
    /// longer name.
    static func matchName(_ name: String, names: [String]) -> String? {
        NameMatcher(names).match(name)
    }

    /// `matchName` with the table built once per pass.
    struct NameMatcher {
        private var table: [String: String] = [:]

        init(_ names: [String]) {
            // The first name owning a 16-character prefix keeps it; an exact name always wins.
            for name in names where name.count > ScriptForms.shortNameLength {
                let short = String(name.prefix(ScriptForms.shortNameLength))
                if table[short] == nil { table[short] = name }
            }
            for name in names { table[name] = name }
        }

        func match(_ name: String) -> String? { name.isEmpty ? nil : table[name] }
    }

    /// npm packages whose entry script does not carry the command's name.
    static let packages: [String: String] = [
        "@anthropic-ai/claude-code": "claude",
        "@charmland/crush": "crush",
        "@github/copilot": "copilot",
        "@google/gemini-cli": "gemini",
        "@openai/codex": "codex",
        "@qwen-code/qwen-code": "qwen",
        "@sourcegraph/amp": "amp",
        "opencode-ai": "opencode",
    ]

    static let scriptExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "py"]

    /// `python -m` modules that are a tool's entry point under another name than the tool's.
    static let modules: [String: String] = ["aider.main": "aider"]

    /// Folders that hold installed packages: a script there named after a tool is that tool's.
    static let packageFolders: Set<String> = ["node_modules", "site-packages", "dist-packages"]

    /// The tool a script host runs, from its argv: `python -m <module>`, else the first argument
    /// that is not an option, by the forms in the type's documentation.
    static func tool(arguments: [String], names: [String]) -> String? {
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "-m", index + 1 < arguments.count {
                let module = arguments[index + 1]
                if names.contains(module) { return module }
                if let tool = modules[module], names.contains(tool) { return tool }
                return nil
            }
            if argument.hasPrefix("-") {
                index += 1
                continue
            }
            return toolForScript(argument, names: names)
        }
        return nil
    }

    static func toolForScript(_ path: String, names: [String]) -> String? {
        let file = (path as NSString).lastPathComponent
        let ext = (file as NSString).pathExtension.lowercased()
        let components = path.split(separator: "/").map(String.init)
        let inPackage = components.contains(where: packageFolders.contains)
        if scriptExtensions.contains(ext) {
            let stem = (file as NSString).deletingPathExtension
            if inPackage, names.contains(stem) { return stem }
        } else if names.contains(file), inPackage || components.dropLast().last == "bin" {
            return file
        }
        for (index, component) in components.enumerated() where component == "node_modules" && index + 1 < components.count {
            var package = components[index + 1]
            if package.hasPrefix("@"), index + 2 < components.count { package += "/" + components[index + 2] }
            if let tool = packages[package], names.contains(tool) { return tool }
            if names.contains(package) { return package }
        }
        return nil
    }
}

struct ScriptMatch: Equatable, Sendable {
    var names: [String]
    var tool: String?
}

struct ProcessInfoEntry: Equatable, Sendable {
    var start: Date?
    var cwd: String?
    var firstSeen: Date
}

struct WatcherState: Sendable {
    var activity: [String: CPUActivity] = [:]
    var scripts: [String: ScriptMatch] = [:]
    var info: [String: ProcessInfoEntry] = [:]
    var seen: Set<String> = []
}
