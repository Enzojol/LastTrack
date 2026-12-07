import LastTrackCore
import LastTrackPower
import Foundation
import Testing

@Suite struct CommandTests {
    @Test func argvOfEveryCommand() {
        #expect(PowerCommands.setSleepDisabled(true).argv == ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", "1"])
        #expect(PowerCommands.setSleepDisabled(false).argv == ["/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", "0"])
        #expect(PowerCommands.privilegeCheck.argv == ["/usr/bin/sudo", "-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"])
        #expect(PowerCommands.sleepNow.argv == ["/usr/bin/pmset", "sleepnow"])
        #expect(PowerCommands.olderRuleCheck.argv == ["/usr/bin/sudo", "-n", "-l", "/sbin/shutdown", "-h", "now"])
        #expect(PowerCommands.widerShutdownCheck.argv == ["/usr/bin/sudo", "-n", "-l", "/sbin/shutdown", "-r", "now"])
    }

    @Test func theOlderRuleProbesOnlyListAndHaveADeadline() {
        for command in [PowerCommands.olderRuleCheck, PowerCommands.widerShutdownCheck] {
            #expect(Array(command.arguments.prefix(2)) == ["-n", "-l"])
            #expect(command.timeout == PowerCommands.probeTimeout)
        }
    }

    @Test func sudoCommandsMatchTheRuleVerbatim() {
        // sudoers compares the argument list exactly, so what follows "sudo -n" must be a rule entry.
        for command in [PowerCommands.setSleepDisabled(true), PowerCommands.setSleepDisabled(false)] {
            let afterSudo = command.arguments.dropFirst().joined(separator: " ")
            #expect(SudoersRule.allowedCommands.contains(afterSudo))
        }
    }

    @Test func everyExecutableIsAbsolute() throws {
        let watchdog = PowerCommands.watchdog(appPID: 1, ownershipFlag: URL(filePath: "/x"), heartbeat: URL(filePath: "/y"))
        let prompt = PowerCommands.administratorPrompt(shellScript: "true", prompt: "p")
        for command in [PowerCommands.setSleepDisabled(true), PowerCommands.privilegeCheck,
                        PowerCommands.sleepNow, watchdog, prompt] {
            #expect(command.executable.hasPrefix("/"))
        }
    }

    @Test func runnerRefusesRelativeExecutables() {
        let result = SystemCommandRunner().run(ExternalCommand("pmset", ["-g"]))
        #expect(result.status == 127)
        #expect(throws: CommandRunnerError.relativeExecutable("sh")) {
            _ = try SystemCommandRunner().spawnDetached(ExternalCommand("sh", ["-c", "true"]))
        }
    }

    /// `sleep` is harmless: this exercises the real deadline path.
    @Test func runnerGivesUpAtTheDeadline() {
        let started = ContinuousClock.now
        let result = SystemCommandRunner().run(ExternalCommand("/bin/sleep", ["30"], timeout: 1))
        let elapsed = ContinuousClock.now - started
        #expect(result.status == 124)
        #expect(result.timedOut && !result.succeeded)
        #expect(result.stderr == "timeout")
        #expect(elapsed < .seconds(2))
    }

    @Test func runnerStillCollectsOutputWithinTheDeadline() {
        let result = SystemCommandRunner().run(ExternalCommand("/bin/echo", ["bonjour"], timeout: 5))
        #expect(result == CommandResult(status: 0, stdout: "bonjour\n"))
    }

    @Test func everyCommandHasADeadlineButTheAdministratorPrompt() {
        #expect(PowerCommands.privilegeCheck.timeout == 5)
        #expect(PowerCommands.setSleepDisabled(true).timeout == 15)
        #expect(PowerCommands.sleepNow.timeout != nil)
        #expect(PowerCommands.administratorPrompt(shellScript: "true", prompt: "p").timeout == nil)
    }

    @Test func appleScriptLiteralEscapesQuotesAndBackslashes() {
        #expect(PowerCommands.appleScriptLiteral(#"a"b\c"#) == #""a\"b\\c""#)
        #expect(PowerCommands.appleScriptLiteral("l'été") == "\"l'été\"")
    }

    /// osascript compiles a bare string literal and prints it back: no app is addressed.
    @Test func appleScriptLiteralRoundTripsTheInstallScript() throws {
        let script = try SudoersRule.installScript(for: "alice", home: "/Users/alice")
        let result = SystemCommandRunner().run(ExternalCommand("/usr/bin/osascript", ["-e", "return \(PowerCommands.appleScriptLiteral(script))"]))
        #expect(result.status == 0, "\(result.stderr)")
        #expect(result.stdout == script + "\n")
    }

    @Test func administratorPromptArgv() throws {
        let script = try SudoersRule.installScript(for: "alice", home: "/Users/alice")
        let command = PowerCommands.administratorPrompt(shellScript: script, prompt: PrivilegePromptWording.install)
        #expect(command.executable == "/usr/bin/osascript")
        #expect(command.arguments.count == 2)
        #expect(command.arguments[0] == "-e")
        #expect(
            command.arguments[1]
                == "do shell script \(PowerCommands.appleScriptLiteral(script)) with prompt \(PowerCommands.appleScriptLiteral(PrivilegePromptWording.install)) with administrator privileges"
        )
    }

    @Test func watchdogScriptTextIsPinned() {
        #expect(
            PowerCommands.watchdogScript == """
                trap '' HUP INT
                last=$(/bin/date +%s)
                since=$last
                while kill -0 "$1" 2>/dev/null; do
                  /bin/sleep 5
                  now=$(/bin/date +%s)
                  if [ $((now - last)) -gt 30 ]; then since=$now; fi
                  last=$now
                  beat=$(/usr/bin/stat -f %m "$3" 2>/dev/null)
                  case "$beat" in ''|*[!0-9]*) beat=0 ;; esac
                  if [ "$beat" -lt "$since" ]; then beat=$since; fi
                  if [ $((now - beat)) -ge "$4" ]; then break; fi
                done
                if [ -e "$2" ]; then /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 && /bin/rm -f "$2"; fi
                """
        )
    }

    @Test func watchdogPassesPidFlagHeartbeatAndLimitAsParametersNotText() {
        let folder = "/Users/a b/Library/Application Support/LastTrack"
        let command = PowerCommands.watchdog(
            appPID: 31337, ownershipFlag: URL(filePath: "\(folder)/sleep-disabled-owned"),
            heartbeat: URL(filePath: "\(folder)/sleep-disabled-heartbeat"))
        #expect(command.argv == [
            "/bin/sh", "-c", PowerCommands.watchdogScript, "lasttrack-watchdog", "31337",
            "\(folder)/sleep-disabled-owned", "\(folder)/sleep-disabled-heartbeat", "180",
        ])
        #expect(PowerCommands.watchdogHeartbeatLimit == 180)
        #expect(!PowerCommands.watchdogScript.contains("31337"))
        #expect(!PowerCommands.watchdogScript.contains("180"))
    }

    @Test func theWatchdogRunsOnlyToolsAtAbsolutePaths() {
        for tool in ["/bin/date", "/bin/sleep", "/usr/bin/stat", "/usr/bin/sudo", "/usr/bin/pmset", "/bin/rm"] {
            #expect(PowerCommands.watchdogScript.contains(tool))
            #expect(FileManager.default.isExecutableFile(atPath: tool), "\(tool)")
        }
    }

    @Test func shellScriptsParse() throws {
        for script in [PowerCommands.watchdogScript, try SudoersRule.installScript(for: "alice", home: "/Users/alice"), SudoersRule.removeScript(resetSleepDisabled: true)] {
            // -n: read and parse only, execute nothing.
            let result = SystemCommandRunner().run(ExternalCommand("/bin/sh", ["-n", "-c", script]))
            #expect(result.status == 0, "\(result.stderr)")
        }
    }

    @Test func appleEventPermissionStatusMapping() {
        #expect(LoginwindowShutdownEvent.permission(forStatus: 0) == .granted)
        #expect(LoginwindowShutdownEvent.permission(forStatus: -1743) == .denied)
        #expect(LoginwindowShutdownEvent.permission(forStatus: -1744) == .wouldPrompt)
        #expect(LoginwindowShutdownEvent.permission(forStatus: -600) == .unknown)
    }
}
