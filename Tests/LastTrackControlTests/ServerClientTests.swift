@testable import LastTrackControl
import LastTrackCore
import Darwin
import Foundation
import Testing

@Suite struct ServerClientTests {
    @Test func clientFailsWhenNoSocketExists() async {
        let socket = TempSocket()
        await #expect(throws: ControlClientError.appUnreachable) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 1)
        }
    }

    @Test func requestAndResponseRoundTrip() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }

        let client = ControlClient(socketPath: socket.path)
        let response = try await client.sendAsync(.setLidAwake(on: true, scope: .always))

        #expect(response == .success(sampleReport()))
        #expect(log.requests == [.setLidAwake(on: true, scope: .always)])
    }

    @Test func everyRequestKindReachesTheHandler() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }
        let all: [ControlRequest] = [
            .status, .setLidAwake(on: false, scope: nil), .armShutdown(grace: 90), .armShutdown(grace: nil),
            .disarmShutdown, .cancelCountdown, .doctor,
        ]
        let client = ControlClient(socketPath: socket.path)
        for request in all { _ = try await client.sendAsync(request) }
        #expect(log.requests == all)
    }

    @Test func failureAndDoctorResponsesSurvive() async throws {
        let socket = TempSocket()
        let doctor = DoctorReport(
            privilegeRule: .missing, appleEventPermission: .wouldPrompt, loginItem: .enabled, appVersion: "0.1.0",
            cliVersion: "0.1.0", macOSVersion: "26.6.1", claudeVersion: nil, dryRun: true, ownsSleepDisabled: false,
            notes: ["une remarque"])
        let server = try startServer(on: socket) { request in
            request == .doctor ? .success(doctor) : .failure(.permissionMissing, "Permission needed.")
        }
        defer { server.stop() }
        let client = ControlClient(socketPath: socket.path)

        #expect(try await client.sendAsync(.doctor) == .success(doctor))
        let refused = try await client.sendAsync(.setLidAwake(on: true, scope: nil))
        #expect(refused.ok == false)
        #expect(refused.error == ControlFailure(code: .permissionMissing, message: "Permission needed."))
    }

    // MARK: Files and permissions

    @Test func socketIs0600InANew0700Folder() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket)
        defer { server.stop() }

        #expect(try mode(of: socket.path) == 0o600)
        #expect(try mode(of: socket.folder) == 0o700)
    }

    @Test func anExistingOwnFolderIsTightenedTo0700() async throws {
        let socket = TempSocket(createFolder: true)
        chmod(socket.folder.path, 0o755)
        let server = try startServer(on: socket)
        defer { server.stop() }

        #expect(try mode(of: socket.folder) == 0o700)
        #expect(try mode(of: socket.path) == 0o600)
    }

    @Test func staleSocketFileIsReplaced() async throws {
        let socket = TempSocket(createFolder: true)
        try leaveStaleSocket(at: socket.path)
        #expect(FileManager.default.fileExists(atPath: socket.path.path))
        await #expect(throws: ControlClientError.appUnreachable) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 1)
        }

        let server = try startServer(on: socket)
        defer { server.stop() }

        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    @Test func aRegularFileAtThePathIsNeverDeleted() async throws {
        let socket = TempSocket(createFolder: true)
        try Data("precious".utf8).write(to: socket.path)
        let server = ControlServer(socketPath: socket.path) { _, _ in .failure(.refused, "x") }

        #expect(throws: ControlServerError.pathOccupied(socket.path.path)) { try server.start() }
        #expect(try String(contentsOf: socket.path, encoding: .utf8) == "precious")
    }

    @Test func aLiveServerIsNotStolenFrom() async throws {
        let socket = TempSocket()
        let first = try startServer(on: socket)
        defer { first.stop() }
        let second = ControlServer(socketPath: socket.path) { _, _ in .failure(.refused, "second") }

        #expect(throws: ControlServerError.alreadyRunning) { try second.start() }
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status) == .success(sampleReport()))
        // The failed second start must not have removed the file either.
        second.stop()
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    @Test func aHeldLockTurnsASecondInstanceAwayAndLeavesTheSocketFileAlone() async throws {
        // The first instance holds the lock but has not listened yet: its socket file does not
        // answer, and must not be taken for a stale one.
        let socket = TempSocket(createFolder: true)
        try leaveStaleSocket(at: socket.path)
        let lock = open(socket.folder.appending(path: "c.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        #expect(lock >= 0)
        #expect(flock(lock, LOCK_EX | LOCK_NB) == 0)
        let second = ControlServer(socketPath: socket.path) { _, _ in .failure(.refused, "second") }

        #expect(throws: ControlServerError.alreadyRunning) { try second.start() }
        #expect(FileManager.default.fileExists(atPath: socket.path.path))

        close(lock)
        try await startOnceTheLockIsFree(second)
        defer { second.stop() }
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status) == .failure(.refused, "second"))
    }

    @Test func theLockIsFreeAgainOnceTheFirstInstanceStops() async throws {
        let socket = TempSocket()
        let first = try startServer(on: socket)
        let second = ControlServer(socketPath: socket.path) { _, _ in .failure(.refused, "second") }
        #expect(throws: ControlServerError.alreadyRunning) { try second.start() }

        first.stop()

        try await startOnceTheLockIsFree(second)
        defer { second.stop() }
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status) == .failure(.refused, "second"))
    }

    @Test func theLockSitsNextToTheSocket() {
        #expect(ControlServer.defaultLockPath(for: URL(filePath: "/a/control-dry-run.sock")).path == "/a/control-dry-run.lock")
        #expect(ControlServer.defaultLockPath(for: URL(filePath: "/a/c")).path == "/a/c.lock")
    }

    @Test func socketPathThatDoesNotFitIsRejected() async {
        let long = FileManager.default.temporaryDirectory.appending(path: String(repeating: "x", count: 120) + ".sock")
        let server = ControlServer(socketPath: long) { _, _ in .failure(.refused, "x") }
        #expect(throws: ControlServerError.socketPathTooLong(long.path)) { try server.start() }
    }

    @Test func stopRemovesTheFileAndIsIdempotentAndRestartable() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket)
        try server.start()  // second start while running: no-op
        server.stop()
        server.stop()

        #expect(!FileManager.default.fileExists(atPath: socket.path.path))
        await #expect(throws: ControlClientError.appUnreachable) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 1)
        }
        try server.start()
        defer { server.stop() }
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    @Test func stopLeavesASuccessorsSocketAlone() async throws {
        let socket = TempSocket()
        let old = try startServer(on: socket)
        // A crash-and-restart: the new instance replaces the file while the old object lingers.
        // A crashed process gives its lock back, which another lock file stands in for here.
        unlink(socket.path.path)
        let new = ControlServer(socketPath: socket.path, lockPath: socket.folder.appending(path: "other.lock")) { _, _ in
            .success(sampleReport())
        }
        try new.start()
        defer { new.stop() }

        old.stop()

        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    // MARK: Bad input

    @Test(arguments: [
        "this is not json\n",
        "\n",
        "{}\n",
        #"{"cmd":"reboot"}"# + "\n",
        #"{"cmd":"setLidAwake"}"# + "\n",
        #"{"cmd":"armShutdown","grace":-5}"# + "\n",
        #"{"cmd":"armShutdown","grace":99999}"# + "\n",
        "\u{1}\u{2}\u{ff}\n",
        "[1,2,3]\n",
    ])
    func malformedLinesGetABadRequestAndTheServerSurvives(line: String) async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }

        let reply = try await rawExchange(socket: socket.path, bytes: Data(line.utf8))
        let response = try ControlWire.decodeLine(ControlResponse.self, from: reply)

        #expect(response.ok == false)
        #expect(response.error?.code == .badRequest)
        #expect(log.requests.isEmpty)
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    @Test func oversizedLineGetsABadRequest() async throws {
        let socket = TempSocket()
        let log = RequestLog()
        let server = try startServer(on: socket, log: log)
        defer { server.stop() }

        let reply = try await rawExchange(socket: socket.path, bytes: Data(repeating: 0x61, count: ControlWire.maxLineBytes + 10))
        let response = try ControlWire.decodeLine(ControlResponse.self, from: reply)

        #expect(response.error?.code == .badRequest)
        #expect(log.requests.isEmpty)
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    @Test func aRequestWithoutNewlineIsServedWhenTheClientHalfCloses() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket)
        defer { server.stop() }

        let reply = try await rawExchange(socket: socket.path, bytes: Data(#"{"cmd":"status"}"#.utf8), halfClose: true)

        #expect(try ControlWire.decodeLine(ControlResponse.self, from: reply).ok)
    }

    @Test func aClientThatConnectsAndGoesSilentDoesNotBlockOthers() async throws {
        let socket = TempSocket()
        // The margin between the timeout and the limit below is wide on purpose: under a fully
        // parallel test run a plain status round trip has taken more than 1 s.
        let server = ControlServer(socketPath: socket.path, connectionTimeout: 5) { _, _ in .success(sampleReport()) }
        try server.start()
        defer { server.stop() }

        let silent = try connectRaw(socket.path)
        defer { close(silent) }

        let started = ContinuousClock.now
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
        #expect(started.duration(to: .now) < .seconds(4))

        // The silent one is told off after the connection timeout, then dropped.
        let reply = await offThePool {
            SocketSupport.readLine(fd: silent, maxBytes: 4096, deadline: SocketSupport.deadline(after: 10))
        }
        guard case .line(let data) = reply else {
            Issue.record("expected a bad-request line, got \(reply)")
            return
        }
        #expect(try ControlWire.decodeLine(ControlResponse.self, from: data).error?.code == .badRequest)
    }

    @Test func silentClientsPastTheBoundCannotHoldUpARequest() async throws {
        let socket = TempSocket()
        // A long timeout, so no silent client gives up and frees its place during the test.
        let server = ControlServer(socketPath: socket.path, connectionTimeout: 30) { _, _ in .success(sampleReport()) }
        try server.start()
        defer { server.stop() }

        // More than the 64 dispatch workers of the process: unbounded, each would sit in a silent
        // client's read and the request would wait for the timeout.
        var opened: [Int32] = []
        defer { for fd in opened { close(fd) } }
        for _ in 0..<80 { opened.append(try await connectRawWhenThereIsRoom(socket.path)) }
        let silent = opened

        let started = ContinuousClock.now
        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 10) == .success(sampleReport()))
        // Far below the 30 s timeout, with room for a loaded machine.
        #expect(started.duration(to: .now) < .seconds(4))

        // Those past the bound are closed without an answer; the others still wait.
        let closed = await offThePool { () -> Int in
            let deadline = ContinuousClock.now + .seconds(10)
            while true {
                let count = silent.filter(isClosedWithoutAnAnswer).count
                if count >= silent.count - ControlServer.maxWaitingConnections || ContinuousClock.now >= deadline { return count }
                usleep(10_000)
            }
        }
        #expect(closed == silent.count - ControlServer.maxWaitingConnections)
    }

    @Test func aClientThatDisconnectsEarlyDoesNotCrashTheServer() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in
            try? await Task.sleep(for: .milliseconds(100))
            return .success(sampleReport())
        }
        defer { server.stop() }

        for _ in 0..<20 {
            let fd = try connectRaw(socket.path)
            _ = write(fd, #"{"cmd":"status"}"# + "\n", 16)
            close(fd)
        }
        try await Task.sleep(for: .milliseconds(300))

        #expect(try await ControlClient(socketPath: socket.path).sendAsync(.status).ok)
    }

    // MARK: Concurrency and timeouts

    @Test func manyClientsAtOnceEachGetTheirOwnAnswer() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { request in
            try? await Task.sleep(for: .milliseconds(50))
            guard case .armShutdown(let grace, _) = request else { return .failure(.badRequest, "unexpected") }
            return .failure(.refused, "grace \(Int(grace ?? -1))")
        }
        defer { server.stop() }
        let client = ControlClient(socketPath: socket.path)
        let results = ResultBox(count: 40)

        // A thread each, so the blocking clients cannot starve the server's own tasks.
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask {
                    let response = await offThePool { try? client.send(.armShutdown(grace: TimeInterval(index)), timeout: 10) }
                    results.set(index, response?.error?.message)
                }
            }
        }

        #expect(results.values == (0..<40).map { "grace \($0)" })
    }

    @Test func slowHandlerMakesTheClientTimeOutNotHang() async throws {
        let socket = TempSocket()
        let server = try startServer(on: socket) { _ in
            try? await Task.sleep(for: .seconds(10))
            return .success(sampleReport())
        }
        defer { server.stop() }

        let started = ContinuousClock.now
        await #expect(throws: ControlClientError.timeout) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 0.3)
        }
        // Far below the handler's 10 s, with room for a loaded machine.
        #expect(started.duration(to: .now) < .seconds(5))
    }

    @Test func garbageFromTheServerIsMalformedResponse() async throws {
        let socket = TempSocket(createFolder: true)
        let listener = try RawListener(path: socket.path, reply: Data("not a response\n".utf8))
        defer { listener.close() }

        await #expect(throws: ControlClientError.malformedResponse) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 2)
        }
    }

    @Test func aServerThatHangsUpIsMalformedResponse() async throws {
        let socket = TempSocket(createFolder: true)
        let listener = try RawListener(path: socket.path, reply: Data())
        defer { listener.close() }

        await #expect(throws: ControlClientError.malformedResponse) {
            try await ControlClient(socketPath: socket.path).sendAsync(.status, timeout: 2)
        }
    }
}

// MARK: Helpers

private func mode(of url: URL) throws -> mode_t {
    var info = stat()
    guard stat(url.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return info.st_mode & 0o777
}

/// Binds a socket and abandons it without unlinking, as a crashed app would.
private func leaveStaleSocket(at url: URL) throws {
    let (address, length) = try #require(SocketSupport.makeAddress(path: url.path))
    let fd = try #require(SocketSupport.makeSocket())
    #expect(SocketSupport.bind(fd: fd, address: address, length: length) == 0)
    close(fd)
}

/// Starts `server`, giving the instance lock a moment to come free. A process another test spawns
/// at the very moment the lock was given back can hold a copy of the lock's file description for
/// the instant between its fork and its exec, so the lock is not always free on the first try.
private func startOnceTheLockIsFree(_ server: ControlServer) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while true {
        do {
            try server.start()
            return
        } catch ControlServerError.alreadyRunning where ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

private func connectRaw(_ url: URL) throws -> Int32 {
    let (address, length) = try #require(SocketSupport.makeAddress(path: url.path))
    let fd = try #require(SocketSupport.makeSocket())
    #expect(SocketSupport.connect(fd: fd, address: address, length: length) == 0)
    return fd
}

/// Connects, retrying while the server's accept backlog is full (a non-blocking connect then
/// answers EAGAIN), as the real client does.
private func connectRawWhenThereIsRoom(_ url: URL) async throws -> Int32 {
    let (address, length) = try #require(SocketSupport.makeAddress(path: url.path))
    let fd = try #require(SocketSupport.makeSocket())
    let deadline = ContinuousClock.now + .seconds(5)
    while SocketSupport.connect(fd: fd, address: address, length: length) != 0 {
        let code = errno
        guard code == EAGAIN || code == EINTR, ContinuousClock.now < deadline else {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        try await Task.sleep(for: .milliseconds(5))
    }
    return fd
}

/// True once the server has closed `fd` and sent nothing on it.
private func isClosedWithoutAnAnswer(_ fd: Int32) -> Bool {
    var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    guard poll(&descriptor, 1, 0) > 0 else { return false }
    var byte: UInt8 = 0
    return recv(fd, &byte, 1, MSG_PEEK) == 0
}

/// Sends raw bytes and returns the first reply line (without waiting for a close).
private func rawExchange(socket: URL, bytes: Data, halfClose: Bool = false) async throws -> Data {
    let fd = try connectRaw(socket)
    defer { close(fd) }
    let outcome = await offThePool {
        SocketSupport.writeAll(fd: fd, data: bytes, deadline: SocketSupport.deadline(after: 5))
        if halfClose { shutdown(fd, SHUT_WR) }
        return SocketSupport.readLine(fd: fd, maxBytes: ControlWire.maxLineBytes, deadline: SocketSupport.deadline(after: 5))
    }
    switch outcome {
    case .line(let data): return data
    case .endOfStream(let data): return data
    case .tooLong, .timeout, .failed: throw ControlClientError.timeout
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String?]
    init(count: Int) { storage = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: String?) { lock.withLock { storage[index] = value } }
    var values: [String?] { lock.withLock { storage } }
}

/// A hand-rolled server that answers every connection with fixed bytes, to test the client against
/// misbehaving peers.
private final class RawListener: @unchecked Sendable {
    private let fd: Int32
    private let path: URL

    init(path: URL, reply: Data) throws {
        self.path = path
        let (address, length) = try #require(SocketSupport.makeAddress(path: path.path))
        fd = try #require(SocketSupport.makeSocket())
        #expect(SocketSupport.bind(fd: fd, address: address, length: length) == 0)
        #expect(listen(fd, 8) == 0)
        let listenFD = fd
        let thread = Thread {
            while true {
                guard case .ready = SocketSupport.wait(fd: listenFD, events: Int16(POLLIN), deadline: SocketSupport.deadline(after: 5)) else { return }
                let client = accept(listenFD, nil, nil)
                if client < 0 { return }
                SocketSupport.configure(client)
                _ = SocketSupport.readLine(fd: client, maxBytes: 4096, deadline: SocketSupport.deadline(after: 2))
                if !reply.isEmpty { SocketSupport.writeAll(fd: client, data: reply, deadline: SocketSupport.deadline(after: 2)) }
                Darwin.close(client)
            }
        }
        thread.start()
    }

    func close() {
        Darwin.close(fd)
        unlink(path.path)
    }
}
