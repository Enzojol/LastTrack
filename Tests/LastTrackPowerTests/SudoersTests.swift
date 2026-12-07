import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@Suite struct SudoersTests {
    @Test func ruleTextIsExactlyTheSpecLine() throws {
        #expect(
            try SudoersRule.text(for: "longusername")
                == "longusername ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n"
        )
    }

    @Test func theRuleGrantsOnlyTheTwoPmsetWrites() throws {
        #expect(SudoersRule.allowedCommands == ["/usr/bin/pmset -a disablesleep 0", "/usr/bin/pmset -a disablesleep 1"])
        #expect(!(try SudoersRule.text(for: "alice")).contains("shutdown"))
    }

    @Test(arguments: [
        "longusername", "_svc", "a", "a-b_c9", "x1-", "john.smith", "Robin", "Alice", "J.Doe", "a.b", "Ab_C9",
        "x.", String(repeating: "a", count: 255),
    ])
    func acceptsUserNamesSudoersTakesUnquoted(_ name: String) throws {
        #expect(SudoersRule.isValidUserName(name))
        #expect(try SudoersRule.text(for: name).hasPrefix("\(name) ALL=(root) NOPASSWD: "))
    }

    @Test(arguments: [
        "", "1abc", "-n", ".hidden", "a b", "bob ALL=(ALL) NOPASSWD: ALL", "eve\nroot ALL=(ALL) ALL",
        "eve'; rm -rf /; '", "a\"b", "a\\b", "a,b", "%admin", "+group", "#0", "a:b", "a=b", "é", "zoé", "ａlice",
        "alice\u{0}", "alice\t", "alice\u{85}", "$(id)", "`id`", "a/b", "a*", "a!", "a@b", "a(b)",
        // A word of capitals, digits and underscores that starts with a capital is an alias to sudoers.
        "ALL", "ADMINS", "A_1", "X",
        "Defaults", "User_Alias", "Runas_Alias", "Host_Alias", "Cmnd_Alias", "Cmd_Alias",
        String(repeating: "a", count: 256),
    ])
    func rejectsEverythingElse(_ name: String) {
        #expect(!SudoersRule.isValidUserName(name))
        #expect(throws: PowerControlError.invalidUserName(name)) { try SudoersRule.text(for: name) }
        #expect(throws: PowerControlError.invalidUserName(name)) { try SudoersRule.installScript(for: name, home: "/Users/x") }
    }

    /// visudo checks the syntax only; it reads the file as the current user and installs nothing.
    @Test(arguments: ["john.smith", "Robin", "_svc", "a-b.c_d", "x."])
    func visudoAcceptsTheWidenedNames(_ name: String) throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "lasttrack-name-\(UUID().uuidString)")
        try SudoersRule.text(for: name).write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = SystemCommandRunner().run(ExternalCommand("/usr/sbin/visudo", ["-cf", file.path(percentEncoded: false)]))
        #expect(result.status == 0, "\(result.stderr)")
        #expect(!result.stderr.contains("Alias"), "read as a user, not as an alias")
    }

    @Test func installScriptIsExact() throws {
        let expected = "umask 077; t=$(/usr/bin/mktemp /tmp/lasttrack-sudoers.XXXXXX) || exit 1; "
            + "/usr/bin/printf '%s\\n' 'alice ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1' "
            + "> \"$t\" && /usr/sbin/visudo -cf \"$t\" && /usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/lasttrack; "
            + "s=$?; /bin/rm -f \"$t\"; [ $s -eq 0 ] || exit $s; "
            + "t=$(/usr/bin/mktemp /tmp/lasttrack-boot-reset.XXXXXX) || exit 1; "
            + "/usr/bin/printf '%s\\n' '\(try BootResetDaemon.plist(home: "/Users/alice"))' > \"$t\" && /usr/bin/plutil -lint -s \"$t\" "
            + "&& /usr/bin/install -m 0644 -o root -g wheel \"$t\" /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist; "
            + "s=$?; /bin/rm -f \"$t\"; exit $s"
        #expect(try SudoersRule.installScript(for: "alice", home: "/Users/alice") == expected)
    }

    // MARK: Boot-reset daemon

    @Test func theBootResetPlistRunsTheFixedScriptOnceAtBootForTheOwnersFolder() throws {
        let plist = try BootResetDaemon.plist(home: "/Users/alice")
        #expect(!plist.contains("'"), "single-quoted by the install script")
        let parsed = try #require(
            try PropertyListSerialization.propertyList(from: Data(plist.utf8), format: nil) as? [String: Any])
        #expect(parsed["Label"] as? String == "dev.lasttrack.boot-reset")
        #expect(parsed["RunAtLoad"] as? Bool == true)
        #expect(parsed["KeepAlive"] == nil)
        #expect(Set(parsed.keys) == ["Label", "ProgramArguments", "RunAtLoad"])
        let arguments = try #require(parsed["ProgramArguments"] as? [String])
        #expect(arguments == [
            "/bin/sh", "-c", BootResetDaemon.script, "lasttrack-boot-reset",
            "/Users/alice/Library/Application Support/LastTrack",
        ])
    }

    @Test(arguments: [
        ("/Volumes/Data/Users/john.smith", "/Volumes/Data/Users/john.smith/Library/Application Support/LastTrack"),
        ("/Users/Zoé Martin/", "/Users/Zoé Martin/Library/Application Support/LastTrack"),
        ("/Users/a&b", "/Users/a&b/Library/Application Support/LastTrack"),
    ])
    func theSupportFolderComesFromTheRealHome(_ home: String, _ folder: String) throws {
        #expect(try BootResetDaemon.supportFolder(home: home) == folder)
        let parsed = try #require(
            try PropertyListSerialization.propertyList(from: Data(BootResetDaemon.plist(home: home).utf8), format: nil)
                as? [String: Any])
        #expect((parsed["ProgramArguments"] as? [String])?.last == folder)
    }

    @Test(arguments: [
        "", "/", "Users/alice", "~/x", "/Users/o'brien", "/Users/a\nb", "/Users/a\u{0}", "/Users/a\tb", "/Users/a\u{7F}",
        "/Users/a\u{85}", "/Users/../etc", "/Users/./alice", "/Users//alice",
    ])
    func aHomeTheScriptCannotCarryIsRefused(_ home: String) {
        #expect(!BootResetDaemon.isValidHomeFolder(home))
        #expect(throws: PowerControlError.invalidHomeFolder(home)) { try BootResetDaemon.plist(home: home) }
        #expect(throws: PowerControlError.invalidHomeFolder(home)) { try SudoersRule.installScript(for: "alice", home: home) }
    }

    /// Runs only the folder check of the daemon's program, with `echo` in place of everything after
    /// it: nothing is reset and no file is touched.
    @Test(arguments: [
        ("/Users/alice/Library/Application Support/LastTrack", true),
        ("/Volumes/Data/Users/john.smith/Library/Application Support/LastTrack", true),
        ("/Users/Zoé Martin/Library/Application Support/LastTrack", true),
        ("/Library/Application Support/LastTrack", false),
        ("Users/alice/Library/Application Support/LastTrack", false),
        ("/Users/alice/../../etc/Library/Application Support/LastTrack", false),
        ("/Users/alice/./Library/Application Support/LastTrack", false),
        ("/etc", false),
        ("", false),
    ])
    func theDaemonChecksItsFolderArgument(_ folder: String, _ accepted: Bool) {
        let check = (["d=$1"] + BootResetDaemon.folderCheck + ["echo accepted"]).joined(separator: "; ")
        #expect(BootResetDaemon.script.hasPrefix((["d=$1"] + BootResetDaemon.folderCheck).joined(separator: "; ")))
        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-c", check, "lasttrack-boot-reset", folder]))
        #expect(result.status == 0)
        #expect(result.stdout == (accepted ? "accepted\n" : ""))
    }

    @Test func theBootResetScriptResetsOnlyWhenOneOfOurRealFlagsExists() {
        let script = BootResetDaemon.script
        #expect(!script.contains("'"))
        #expect(script.contains(#"for f in "$d"/sleep-disabled-owned "$d"/sleep-disabled-owned.*; do"#))
        #expect(!script.contains("dry-run"))
        // pmset only after the flag check, never unconditionally.
        let check = try! #require(script.range(of: #"[ -n "$found" ] || exit 0"#))
        let reset = try! #require(script.range(of: "/usr/bin/pmset -a disablesleep 0"))
        #expect(check.upperBound <= reset.lowerBound)
        #expect(script.components(separatedBy: "pmset").count == 2, "one pmset call")
        #expect(!script.contains("disablesleep 1"))
        // The folder check comes before anything is read or reset.
        let folderCheck = try! #require(script.range(of: BootResetDaemon.folderCheck.joined(separator: "; ")))
        #expect(folderCheck.upperBound <= check.lowerBound)
    }

    @Test func removeScriptResetsOnlyWhenOwned() {
        #expect(SudoersRule.removeScript(resetSleepDisabled: false)
            == "/bin/rm -f /etc/sudoers.d/lasttrack; /bin/rm -f /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist")
        #expect(
            SudoersRule.removeScript(resetSleepDisabled: true)
                == "/usr/bin/pmset -a disablesleep 0; /bin/rm -f /etc/sudoers.d/lasttrack; /bin/rm -f /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist"
        )
    }

    /// Runs the install pipeline as the current user with the root-only steps swapped for copies
    /// into a temp folder: the rule must equal the rule text and pass `visudo -cf`, the daemon plist
    /// must pass `plutil -lint`. Nothing is installed and the boot-reset program is not run.
    @Test func installPipelineWritesAFileVisudoAccepts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lasttrack-sudoers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "lasttrack").path(percentEncoded: false)
        let user = NSUserName()
        let home = NSHomeDirectory()
        try #require(SudoersRule.isValidUserName(user))

        let real = try SudoersRule.installScript(for: user, home: home)
        let rootStep = "/usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/lasttrack"
        try #require(real.contains(rootStep))
        let daemonStep = "/usr/bin/install -m 0644 -o root -g wheel \"$t\" /Library/LaunchDaemons/dev.lasttrack.boot-reset.plist"
        try #require(real.contains(daemonStep))
        let daemonOutput = folder.appending(path: "boot-reset.plist").path(percentEncoded: false)
        let sandboxed = real
            .replacingOccurrences(of: rootStep, with: "/bin/cp \"$t\" '\(output)'")
            .replacingOccurrences(of: daemonStep, with: "/bin/cp \"$t\" '\(daemonOutput)'")
            .replacingOccurrences(of: "/tmp/lasttrack-sudoers.XXXXXX", with: "'\(folder.path(percentEncoded: false))/tmp.XXXXXX'")
            .replacingOccurrences(of: "/tmp/lasttrack-boot-reset.XXXXXX", with: "'\(folder.path(percentEncoded: false))/tmp2.XXXXXX'")
        try #require(!sandboxed.contains("/etc/") && !sandboxed.contains("/tmp/lasttrack") && !sandboxed.contains("/Library/LaunchDaemons"))

        let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-c", sandboxed]))
        #expect(result.status == 0, "\(result.stderr)")
        #expect(result.stdout.contains("parsed OK"))
        #expect(try String(contentsOfFile: output, encoding: .utf8) == SudoersRule.text(for: user))
        #expect(try String(contentsOfFile: daemonOutput, encoding: .utf8) == BootResetDaemon.plist(home: home) + "\n")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(leftovers.sorted() == ["boot-reset.plist", "lasttrack"], "the temp files are removed")
    }

    @Test func visudoRejectsABrokenRuleSoTheCheckDiscriminates() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "lasttrack-bad-\(UUID().uuidString)")
        try "alice ALL=root NOPASSWD: pmset\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = SystemCommandRunner().run(ExternalCommand("/usr/sbin/visudo", ["-cf", file.path(percentEncoded: false)]))
        #expect(result.status != 0)
    }
}
