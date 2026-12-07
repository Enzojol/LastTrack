import LastTrackControl
import LastTrackCore
import Foundation

/// A throwaway folder holding one socket path, short enough for `sun_path`.
final class TempSocket: Sendable {
    let folder: URL
    let path: URL

    init(createFolder: Bool = false) {
        folder = FileManager.default.temporaryDirectory.appending(
            path: "lt-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        path = folder.appending(path: "c.sock", directoryHint: .notDirectory)
        if createFolder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// Collects what the CLI writes.
final class Capture: Sendable {
    private let outBuffer = Locked("")
    private let errBuffer = Locked("")
    var out: String { outBuffer.withLock { $0 } }
    var err: String { errBuffer.withLock { $0 } }
    func write(_ text: String) { outBuffer.withLock { $0 += text } }
    func writeError(_ text: String) { errBuffer.withLock { $0 += text } }
}

/// Records every request a server handler saw.
final class RequestLog: Sendable {
    private let storage = Locked<[ControlRequest]>([])
    var requests: [ControlRequest] { storage.withLock { $0 } }
    func add(_ request: ControlRequest) { storage.withLock { $0.append(request) } }
}

let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)

func sampleReport(
    app: AppPresence = .running, snapshot: Snapshot? = nil, policy: PolicyState? = .initial,
    dryRun: Bool? = false
) -> StatusReport {
    StatusReport(
        app: app, snapshot: snapshot ?? .sampleBusyNight(now: referenceDate), now: referenceDate,
        policy: policy, power: policy == nil ? nil : .unknown, dryRun: dryRun)
}

/// A real server on a temporary socket whose handler answers from `respond`, in the language the
/// request asks for (as the app builds its replies).
func startServer(
    on socket: TempSocket, log: RequestLog = RequestLog(),
    respond: @escaping @Sendable (ControlRequest) async -> ControlResponse = { _ in .success(sampleReport()) }
) throws -> ControlServer {
    let server = ControlServer(socketPath: socket.path) { request, language in
        log.add(request)
        return await Language.withLanguage(language) { await respond(request) }
    }
    try server.start()
    return server
}

func makeEnvironment(
    socket: URL, capture: Capture,
    snapshot: @escaping @Sendable () -> Snapshot = { .empty(at: referenceDate) },
    now: @escaping @Sendable () -> Date = { referenceDate },
    sleep: @escaping @Sendable (TimeInterval) -> Void = { _ in },
    launchApp: @escaping @Sendable () -> Bool = { false },
    language: Language = .english,
    settings: @escaping @Sendable () -> Settings = { .defaults }
) -> CLIEnvironment {
    CLIEnvironment(
        client: ControlClient(socketPath: socket), localSnapshot: snapshot, settings: settings, now: now, sleep: sleep,
        launchApp: launchApp, write: { capture.write($0) }, writeError: { capture.writeError($0) },
        macOSVersion: "26.6.1", launchAttempts: 3, launchRetryInterval: 0,
        // Generous: a reply that should come is never waited for this long, and under a fully
        // parallel run on a loaded machine a fake server has taken more than 2 s to answer.
        requestTimeout: 10, language: language)
}

/// French as the table writes it: ordinary spaces before `:` and `%`, fixed by its typography.
func fr(_ text: String) -> String { FrenchTypography.apply(text) }

/// `body` with French as the current language (task-local: parallel tests are unaffected).
func french<T>(_ body: () throws -> T) rethrows -> T { try Language.withLanguage(.french, body) }

/// Runs blocking work on a thread of its own. Not on a GCD worker: the server answers on the
/// cooperative pool and on its own dispatch queues, and GCD caps its worker threads at 64. A
/// parallel run starts dozens of clients that each block until the server has answered, so on
/// shared workers they take every thread the server needs to answer them, and each waits out its
/// whole deadline. A thread per call is not counted against that cap.
func offThePool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        let thread = Thread { continuation.resume(returning: work()) }
        thread.stackSize = 1 << 20
        thread.start()
    }
}

extension ControlClient {
    func sendAsync(_ request: ControlRequest, timeout: TimeInterval = 5) async throws -> ControlResponse {
        try await offThePool { Result { try self.send(request, timeout: timeout) } }.get()
    }
}
