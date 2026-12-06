import LastTrackCore
@testable import LastTrackScan
import Darwin
import Foundation
import Testing

/// The four on-demand queries and the parent lookup, against a harmless child process.
@Suite struct ProcessQueryTests {
    let inspector = SystemProcessInspector()

    @Test func aChildsArgumentsOneVariableStartAndFolderAreRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lasttrack-cwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = Process()
        child.executableURL = URL(filePath: "/bin/sleep")
        child.arguments = ["30"]
        child.currentDirectoryURL = folder
        let before = Date()
        try child.run()
        let pid = child.processIdentifier
        defer {
            child.terminate()
            child.waitUntilExit()
        }

        #expect(inspector.arguments(pid: pid) == ["/bin/sleep", "30"])
        // The system usually hides the environment of its own platform binaries (`/bin/sleep`):
        // unknown. Where it does not (a machine with system integrity protection off, such as a
        // hosted build runner), the value read is the one the child inherited.
        let path = inspector.environmentValue("PATH", pid: pid)
        #expect(path == nil || path == ProcessInfo.processInfo.environment["PATH"])
        let start = try #require(inspector.startTime(pid: pid))
        #expect(abs(start.timeIntervalSince(before)) < 5)
        let expected = try #require(realpath(folder.path(percentEncoded: false), nil))
        defer { free(expected) }
        #expect(inspector.workingDirectory(pid: pid).map { $0.trimmingSuffix("/") } == String(cString: expected))
        #expect(inspector.parentPID(pid: pid) == getpid())
        #expect(inspector.ancestors(of: pid).first == getpid())
    }

    /// The test runner's launch environment can be read, one variable at a time, when the runner
    /// is not a platform binary (it is not under SwiftPM with Xcode or its Command Line Tools; the
    /// buffer test below covers the parsing either way).
    @Test func oneVariableOfALaunchEnvironmentIsRead() throws {
        let launched = ProcessInfo.processInfo.environment
        let name = try #require(["HOME", "PATH", "USER"].first { launched[$0] != nil })
        guard let value = inspector.environmentValue(name, pid: getpid()) else { return }
        #expect(value == launched[name])
        #expect(inspector.environmentValue(String(name.dropLast()), pid: getpid()) == nil, "a prefix of a name is not the name")
        #expect(inspector.environmentValue("LASTTRACK_SURELY_MISSING_VARIABLE", pid: getpid()) == nil)
        #expect(inspector.environmentValue("A=B", pid: getpid()) == nil)
    }

    @Test func impossiblePidsAnswerNothing() {
        for pid: Int32 in [0, -1, Int32.max] {
            #expect(inspector.arguments(pid: pid) == nil)
            #expect(inspector.environmentValue("PATH", pid: pid) == nil)
            #expect(inspector.startTime(pid: pid) == nil)
            #expect(inspector.workingDirectory(pid: pid) == nil)
            #expect(inspector.parentPID(pid: pid) == nil)
        }
    }

    @Test func theArgumentBufferIsSplitIntoArgvAndEnvironment() {
        var bytes: [UInt8] = []
        withUnsafeBytes(of: Int32(2)) { bytes += $0 }
        bytes += Array("/bin/tool".utf8) + [0, 0, 0]
        bytes += Array("tool".utf8) + [0] + Array("--flag".utf8) + [0]
        bytes += Array("HOME=/h".utf8) + [0] + Array("CLAUDE_CONFIG_DIR=/h/.claude-work".utf8) + [0, 0]
        bytes += Array("AFTER=end".utf8) + [0]
        bytes.withUnsafeBytes { raw in
            let parsed = SystemProcessInspector.parseProcessArguments(raw)
            #expect(parsed?.argv == ["tool", "--flag"])
            guard let start = parsed?.environmentStart else { return }
            let environment = SystemProcessInspector.EnvironmentStrings(bytes: raw, start: start)
            #expect(SystemProcessInspector.value(of: "CLAUDE_CONFIG_DIR", in: environment) == "/h/.claude-work")
            #expect(SystemProcessInspector.value(of: "HOME", in: environment) == "/h")
            #expect(SystemProcessInspector.value(of: "AFTER", in: environment) == nil, "the empty string ends the list")
        }
        [UInt8](repeating: 0, count: 4).withUnsafeBytes { raw in
            #expect(SystemProcessInspector.parseProcessArguments(raw) == nil, "argc 0")
        }
    }
}

@Test func theOpenFilesOfThisProcessIncludeAFileItHoldsOpen() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "lt-open-\(UUID().uuidString).jsonl")
    try Data("x".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let files = try #require(SystemProcessInspector().openFiles(pid: getpid()))
    let resolved = url.resolvingSymlinksInPath().path(percentEncoded: false)
    #expect(files.contains { $0 == resolved || $0.hasSuffix(url.lastPathComponent) })
    #expect(SystemProcessInspector().openFiles(pid: 0) == nil)
}
