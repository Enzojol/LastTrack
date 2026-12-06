import AgentWakeCore
import Foundation

// Parsers for Claude Code's undocumented files. Every field is optional on the wire: unknown
// fields are ignored, a wrong type counts as missing, and a file that cannot give the few
// fields we need is skipped by the caller.

/// `~/.claude/sessions/<pid>.json`.
struct SessionFile: Equatable, Sendable {
    var pid: Int32
    var sessionID: String
    var cwd: String
    var name: String?
    /// Who gave `name`: absent, `user` or `peer` for a name a person chose; `derived` for the
    /// default `<cwd>-<n>`, which says nothing.
    var nameSource: String?
    var status: SessionStatus
    var waitingFor: String?
    var statusUpdatedAt: Date?
    var updatedAt: Date?
    /// Process start, epoch ms on the wire. Files written before it belong to an earlier process.
    var startedAt: Date?
    /// `ps -o lstart=` style string (observed in UTC, C locale), the pid-reuse guard.
    var procStart: String?
    var entrypoint: String?

    /// A name a person gave the session (`nameSource` absent, `user` or `peer`), not the default.
    var userGivenName: String? {
        guard let name else { return nil }
        switch nameSource {
        case nil, "user", "peer": return name
        default: return nil
        }
    }

    /// `procStart` of a file that does not parse as a session, when it has one.
    static func rawProcStart(_ data: Data) -> String? {
        JSONValue.object(data).flatMap { JSONValue.string($0["procStart"]) }
    }

    static func parse(_ data: Data, fallbackPID: Int32?) -> SessionFile? {
        guard let object = JSONValue.object(data) else { return nil }
        guard let pid = JSONValue.int32(object["pid"]) ?? fallbackPID, pid > 0 else { return nil }
        guard let sessionID = JSONValue.string(object["sessionId"]) else { return nil }
        return SessionFile(
            pid: pid,
            sessionID: sessionID,
            cwd: JSONValue.string(object["cwd"]) ?? "",
            name: JSONValue.string(object["name"]),
            nameSource: JSONValue.string(object["nameSource"]),
            status: SessionStatus(parsing: JSONValue.string(object["status"])),
            waitingFor: JSONValue.string(object["waitingFor"]),
            statusUpdatedAt: JSONValue.epochMilliseconds(object["statusUpdatedAt"]),
            updatedAt: JSONValue.epochMilliseconds(object["updatedAt"]),
            startedAt: JSONValue.epochMilliseconds(object["startedAt"]),
            procStart: JSONValue.string(object["procStart"]),
            entrypoint: JSONValue.string(object["entrypoint"])
        )
    }
}

/// `agent-<id>.meta.json`, Agent-tool or workflow.
struct AgentMeta: Equatable, Sendable {
    var agentType: String?
    var description: String?
    var workflowPhase: String?
    /// Only Agent-tool metas carry it; workflow metas never do.
    var finished: Bool
    /// Written (only when true) once the user stopped the agent; dropped from the meta when the
    /// agent is resumed. `sweptByStop` is ignored on purpose: nothing shows a resume clears it.
    var stoppedByUser: Bool = false

    /// The agent has ended: it finished, or the user stopped it.
    var isDone: Bool { finished || stoppedByUser }

    static func parse(_ data: Data) -> AgentMeta? {
        guard let object = JSONValue.object(data) else { return nil }
        return AgentMeta(
            agentType: JSONValue.string(object["agentType"]),
            description: JSONValue.string(object["description"]),
            workflowPhase: JSONValue.string(object["workflowPhase"]),
            finished: JSONValue.bool(object["finished"]) ?? false,
            stoppedByUser: JSONValue.bool(object["stoppedByUser"]) ?? false
        )
    }
}

/// One line of a workflow run's `journal.jsonl`. Only the routing fields are kept: a `result`
/// line also carries the agent's output, which is dropped as soon as the line is parsed.
/// A `failed` line ends one agent; its key may be retried by a later `started` under a new id.
struct JournalEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case started, result, failed, other }
    var kind: Kind
    var agentID: String?
    var key: String?
    var label: String?
    var phase: String?

    static func parse(_ line: UnsafeRawBufferPointer) -> JournalEvent? {
        guard let object = JSONValue.object(line) else { return nil }
        let kind: Kind = switch JSONValue.string(object["type"]) {
        case "started": .started
        case "result": .result
        case "failed": .failed
        default: .other
        }
        return JournalEvent(
            kind: kind,
            agentID: JSONValue.string(object["agentId"]),
            key: JSONValue.string(object["key"]),
            label: JSONValue.string(object["label"]),
            phase: JSONValue.string(object["phase"])
        )
    }
}

enum TranscriptLine {
    /// Cheap prefilters: title lines are tiny, so anything longer than the cap is never parsed.
    static let aiTitleNeedle = Array(#""ai-title""#.utf8)
    static let customTitleNeedle = Array(#""custom-title""#.utf8)
    static let aiTitleMaxLineBytes = 16 * 1024

    enum Title: Equatable {
        /// `{"type":"ai-title","aiTitle":...}`, written by Claude Code several times a session.
        case ai(String)
        /// `{"type":"custom-title","customTitle":...}`, written when the user renames the session.
        case custom(String)
    }

    /// The title an `ai-title` or `custom-title` line carries, whitespace collapsed; nil for every
    /// other line and for an empty title.
    static func title(_ line: UnsafeRawBufferPointer) -> Title? {
        let isAI = LineReader.contains(line, aiTitleNeedle)
        guard isAI || LineReader.contains(line, customTitleNeedle), let object = JSONValue.object(line) else {
            return nil
        }
        switch JSONValue.string(object["type"]) {
        case "ai-title": return cleaned(object["aiTitle"]).map(Title.ai)
        case "custom-title": return cleaned(object["customTitle"]).map(Title.custom)
        default: return nil
        }
    }

    private static func cleaned(_ value: Any?) -> String? {
        guard let title = JSONValue.string(value) else { return nil }
        let cleaned = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Top-level `timestamp` (ISO 8601, UTC, usually with milliseconds) of a transcript line.
    static func timestamp(_ line: UnsafeRawBufferPointer) -> Date? {
        guard let object = JSONValue.object(line), let raw = JSONValue.string(object["timestamp"]) else {
            return nil
        }
        return parseISO8601(raw)
    }

    static func parseISO8601(_ raw: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(raw)
    }
}

/// Tolerant accessors over `JSONSerialization` output.
enum JSONValue {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func object(_ bytes: UnsafeRawBufferPointer) -> [String: Any]? {
        // Copied on purpose: the reader reuses its buffer once the callback returns.
        guard bytes.count > 1 else { return nil }
        return object(Data(bytes))
    }

    static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.doubleValue
        }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func int32(_ value: Any?) -> Int32? {
        guard let number = number(value), number.rounded() == number,
              number >= Double(Int32.min), number <= Double(Int32.max)
        else { return nil }
        return Int32(number)
    }

    static func bool(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return text == "true" ? true : (text == "false" ? false : nil) }
        return nil
    }

    static func epochMilliseconds(_ value: Any?) -> Date? {
        guard let milliseconds = number(value), milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}
