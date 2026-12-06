import AgentWakeCore
import Foundation

/// Every external command AgentWakePower can run, in one place, so the argv is pinned by tests and
/// the dry-run log shows exactly what the system controller would have executed.
public enum PowerCommands {
    public static let sudo = "/usr/bin/sudo"
    public static let pmset = "/usr/bin/pmset"
    public static let shutdown = "/sbin/shutdown"
    public static let osascript = "/usr/bin/osascript"
    public static let shell = "/bin/sh"

    /// `sudo -n` never prompts: without the sudoers rule it fails at once instead of hanging.
    public static func setSleepDisabled(_ disabled: Bool) -> ExternalCommand {
        ExternalCommand(sudo, ["-n", pmset, "-a", "disablesleep", disabled ? "1" : "0"])
    }

    /// Exit 0 when the NOPASSWD rule covers the write. Lists only; changes nothing.
    public static let privilegeCheck = ExternalCommand(sudo, ["-n", "-l", pmset, "-a", "disablesleep", "1"])

    public static let sudoShutdown = ExternalCommand(sudo, ["-n", shutdown, "-h", "now"])

    public static let sleepNow = ExternalCommand(pmset, ["sleepnow"])

    /// The single administrator prompt. `shellScript` runs as root under `/bin/sh`.
    public static func administratorPrompt(shellScript: String, prompt: String) -> ExternalCommand {
        let source = "do shell script \(appleScriptLiteral(shellScript)) with prompt \(appleScriptLiteral(prompt)) with administrator privileges"
        return ExternalCommand(osascript, ["-e", source])
    }

    /// AppleScript string literal: only backslash and double quote need escaping.
    public static func appleScriptLiteral(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            default: escaped.append(character)
            }
        }
        return "\"\(escaped)\""
    }

    // MARK: Watchdog

    /// Fixed script; the app pid and flag path arrive as positional parameters, never spliced into
    /// the text. It waits for the app to disappear, then resets SleepDisabled only if the app still
    /// owned it (flag present), and clears the flag.
    public static let watchdogScript = """
        trap '' HUP INT
        while kill -0 "$1" 2>/dev/null; do /bin/sleep 5; done
        if [ -e "$2" ]; then /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 && /bin/rm -f "$2"; fi
        """

    /// `$0` names the process in `ps` so the owner can spot it.
    public static let watchdogProcessName = "agentwake-watchdog"

    public static func watchdog(appPID: Int32, ownershipFlag: URL) -> ExternalCommand {
        ExternalCommand(shell, ["-c", watchdogScript, watchdogProcessName, String(appPID), ownershipFlag.path(percentEncoded: false)])
    }
}
