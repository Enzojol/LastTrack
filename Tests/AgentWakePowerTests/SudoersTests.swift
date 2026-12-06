import AgentWakeCore
import AgentWakePower
import Foundation
import Testing

@Suite struct SudoersTests {
    @Test func ruleTextIsExactlyTheSpecLine() throws {
        #expect(
            try SudoersRule.text(for: "longusername")
                == "longusername ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /sbin/shutdown -h now\n"
        )
    }

    @Test(arguments: ["longusername", "_svc", "a", "a-b_c9", "x1-"])
    func acceptsPlainUserNames(_ name: String) throws {
        #expect(SudoersRule.isValidUserName(name))
        #expect(try SudoersRule.text(for: name).hasPrefix("\(name) ALL=(root) NOPASSWD: "))
    }

    @Test(arguments: [
        "", "Alice", "1abc", "-n", "a b", "bob ALL=(ALL) NOPASSWD: ALL", "eve\nroot ALL=(ALL) ALL",
        "eve'; rm -rf /; '", "a\"b", "a\\b", "a,b", "%admin", "#0", "a:b", "a=b", "é", "ａlice", "alice\u{0}",
        "alice\t", "$(id)", "`id`", "a.b", "a/b", "a*", "ALL",
    ])
    func rejectsHostileUserNames(_ name: String) {
        #expect(!SudoersRule.isValidUserName(name))
        #expect(throws: PowerControlError.invalidUserName(name)) { try SudoersRule.text(for: name) }
        #expect(throws: PowerControlError.invalidUserName(name)) { try SudoersRule.installScript(for: name) }
    }

    @Test func installScriptIsExact() throws {
        let expected = "umask 077; t=$(/usr/bin/mktemp /tmp/agentwake-sudoers.XXXXXX) || exit 1; "
            + "/usr/bin/printf '%s\\n' 'alice ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /sbin/shutdown -h now' "
            + "> \"$t\" && /usr/sbin/visudo -cf \"$t\" && /usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/agentwake; "
            + "s=$?; /bin/rm -f \"$t\"; exit $s"
        #expect(try SudoersRule.installScript(for: "alice") == expected)
    }

    @Test func removeScriptResetsOnlyWhenOwned() {
        #expect(SudoersRule.removeScript(resetSleepDisabled: false) == "/bin/rm -f /etc/sudoers.d/agentwake")
        #expect(
            SudoersRule.removeScript(resetSleepDisabled: true)
                == "/usr/bin/pmset -a disablesleep 0; /bin/rm -f /etc/sudoers.d/agentwake"
        )
    }

    /// Runs the install pipeline as the current user with the root-only step swapped for a copy into
    /// a temp folder: the written file must equal the rule text and pass `visudo -cf`.
    @Test func installPipelineWritesAFileVisudoAccepts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "agentwake-sudoers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "agentwake").path(percentEncoded: false)
        let user = NSUserName()
        try #require(SudoersRule.isValidUserName(user))

        let real = try SudoersRule.installScript(for: user)
        let rootStep = "/usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/agentwake"
        try #require(real.contains(rootStep))
        let sandboxed = real
            .replacingOccurrences(of: rootStep, with: "/bin/cp \"$t\" '\(output)'")
            .replacingOccurrences(of: "/tmp/agentwake-sudoers.XXXXXX", with: "'\(folder.path(percentEncoded: false))/tmp.XXXXXX'")
        try #require(!sandboxed.contains("/etc/") && !sandboxed.contains("/tmp/agentwake"))

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-c", sandboxed]))
        #expect(result.status == 0, "\(result.stderr)")
        #expect(result.stdout.contains("parsed OK"))
        #expect(try String(contentsOfFile: output, encoding: .utf8) == SudoersRule.text(for: user))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(leftovers == ["agentwake"], "the temp file is removed")
    }

    @Test func visudoRejectsABrokenRuleSoTheCheckDiscriminates() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "agentwake-bad-\(UUID().uuidString)")
        try "alice ALL=root NOPASSWD: pmset\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = SystemCommandRunner().run(ExternalCommand("/usr/sbin/visudo", ["-cf", file.path(percentEncoded: false)]))
        #expect(result.status != 0)
    }
}
