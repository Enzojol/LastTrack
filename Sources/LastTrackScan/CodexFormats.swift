import Foundation

// Codex's rollout files (`<codex>/sessions/YYYY/MM/DD/rollout-<time>-<id>.jsonl`), undocumented.
// One JSON object per line: `{"timestamp":"<ISO>","type":"<kind>","payload":{...}}`, kinds
// `session_meta` (first line: `id`, `cwd`, `source`, ...), `event_msg`, `response_item`,
// `turn_context`, `compacted`. A turn opens with an `event_msg` whose payload type is
// `task_started` and closes with `task_complete` or `turn_aborted`, both carrying `turn_id`.
// Only routing fields are kept: the event kind, the turn id, the time, the session id, its
// folder and whether it is a subagent's thread. Message text is never kept.

/// What one rollout line says, reduced to what the reader needs.
enum CodexLine: Equatable, Sendable {
    /// `session_meta`: the session's id, its working folder and whether it is a subagent thread.
    case meta(id: String?, cwd: String?, isSubagent: Bool)
    /// `task_started`.
    case turnStarted(id: String?, at: Date?)
    /// `task_complete` or `turn_aborted`.
    case turnEnded(id: String?, at: Date?)
    /// A line of a kind this reader knows and does not need.
    case other
    /// Not a line of the known format (a new format, or not JSON at all).
    case unrecognized

    /// Lines longer than this are skipped unread (a message line can be megabytes long; the lines
    /// that matter are short, but the first `session_meta` carries the base instructions).
    static let maxLineBytes = 16 << 20

    private static let metaNeedle = Array(#""session_meta""#.utf8)
    private static let eventNeedles = [#""task_started""#, #""task_complete""#, #""turn_aborted""#].map { Array($0.utf8) }
    /// Codex writes compact JSON: the kind of every known line appears in this form.
    private static let knownKinds = ["event_msg", "response_item", "turn_context", "compacted", "session_meta"]
    private static let kindNeedles = knownKinds.map { Array(#""type":"\#($0)""#.utf8) }

    static func parse(_ line: UnsafeRawBufferPointer) -> CodexLine {
        let interesting = LineReader.contains(line, metaNeedle) || eventNeedles.contains { LineReader.contains(line, $0) }
        guard interesting else {
            return kindNeedles.contains { LineReader.contains(line, $0) } ? .other : .unrecognized
        }
        guard let object = JSONValue.object(line) else { return .unrecognized }
        let kind = JSONValue.string(object["type"])
        guard let kind, knownKinds.contains(kind) else { return .unrecognized }
        let payload = object["payload"] as? [String: Any] ?? [:]
        switch kind {
        case "session_meta":
            let source = payload["source"]
            let isSubagent = (source as? [String: Any]).map { $0.keys.contains { $0.lowercased().contains("subagent") } }
                ?? (JSONValue.string(source)?.lowercased().contains("subagent") ?? false)
            return .meta(id: JSONValue.string(payload["id"]), cwd: JSONValue.string(payload["cwd"]), isSubagent: isSubagent)
        case "event_msg":
            let at = JSONValue.string(object["timestamp"]).flatMap(TranscriptLine.parseISO8601)
            let turn = JSONValue.string(payload["turn_id"])
            switch JSONValue.string(payload["type"]) {
            case "task_started": return .turnStarted(id: turn, at: at ?? epoch(payload["started_at"]))
            case "task_complete", "turn_aborted": return .turnEnded(id: turn, at: at ?? epoch(payload["completed_at"]))
            default: return .other
            }
        default:
            return .other
        }
    }

    /// `started_at` / `completed_at`: epoch seconds (milliseconds accepted).
    private static func epoch(_ value: Any?) -> Date? {
        guard let number = JSONValue.number(value), number > 0 else { return nil }
        return Date(timeIntervalSince1970: number > 1e12 ? number / 1000 : number)
    }
}

/// Everything read so far from one rollout file, advanced line by line. Keyed by path, reset when
/// the file is replaced (other inode) or shrinks.
struct CodexRolloutState: Equatable, Sendable {
    var inode: UInt64
    /// Offset after the last complete line read.
    var consumed: Int64 = 0
    var sessionID: String?
    var cwd: String?
    var isSubagent = false
    /// Open turns by id ("" for a turn without one), with their start.
    var openTurns: [String: Date] = [:]
    var lastEndedAt: Date?
    var recognizedLines = 0
    var unrecognizedLines = 0

    init(inode: UInt64) { self.inode = inode }

    /// Lines were read and none of them is of the known format.
    var isUnknownFormat: Bool { recognizedLines == 0 && unrecognizedLines > 0 }

    var hasOpenTurn: Bool { !openTurns.isEmpty }

    /// `fallback` dates a line that carries no time of its own (the file's modification time).
    mutating func apply(_ line: CodexLine, fallback: Date) {
        switch line {
        case .unrecognized:
            unrecognizedLines += 1
            return
        case .other:
            break
        case .meta(let id, let cwd, let isSubagent):
            sessionID = sessionID ?? id
            self.cwd = self.cwd ?? cwd
            self.isSubagent = self.isSubagent || isSubagent
        case .turnStarted(let id, let at):
            // A thread runs one turn at a time: a new start means any earlier one is over, even
            // if its end was never written (a crash).
            openTurns = [id ?? "": at ?? fallback]
        case .turnEnded(let id, let at):
            if let id, openTurns[id] != nil || openTurns[""] == nil {
                openTurns[id] = nil
            } else {
                openTurns.removeAll()
            }
            lastEndedAt = at ?? fallback
        }
        recognizedLines += 1
    }

    /// The session id in a rollout file name, `rollout-<time>-<uuid>.jsonl`.
    static func sessionID(fromFileName name: String) -> String? {
        guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { return nil }
        let stem = name.dropLast(".jsonl".count)
        guard stem.count >= 36 else { return nil }
        let candidate = String(stem.suffix(36))
        return UUID(uuidString: candidate) != nil ? candidate.lowercased() : nil
    }
}
