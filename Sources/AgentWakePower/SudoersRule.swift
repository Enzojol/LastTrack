import AgentWakeCore
import Foundation

/// The NOPASSWD rule and the root scripts that install or remove it.
public enum SudoersRule {
    public static let path = AgentWakePaths.sudoersFile.path(percentEncoded: false)

    /// Commands the rule allows, verbatim. sudoers matches the argument list exactly, so any other
    /// pmset or shutdown invocation still asks for a password.
    public static let allowedCommands = [
        "/usr/bin/pmset -a disablesleep 0",
        "/usr/bin/pmset -a disablesleep 1",
        "/sbin/shutdown -h now",
    ]

    /// `^[a-z_][a-z0-9_-]*$`, checked on Unicode scalars so no look-alike or control character passes.
    public static func isValidUserName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard let first = scalars.first else { return false }
        func isLower(_ s: Unicode.Scalar) -> Bool { s.value >= 0x61 && s.value <= 0x7A }
        func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 0x30 && s.value <= 0x39 }
        guard isLower(first) || first == "_" else { return false }
        return scalars.dropFirst().allSatisfy { isLower($0) || isDigit($0) || $0 == "_" || $0 == "-" }
    }

    /// The file content, one line and a newline.
    public static func text(for user: String) throws -> String {
        guard isValidUserName(user) else { throw PowerControlError.invalidUserName(user) }
        return "\(user) ALL=(root) NOPASSWD: \(allowedCommands.joined(separator: ", "))\n"
    }

    /// Root script for the administrator prompt: the rule, then the boot-reset daemon. Each temp
    /// file is created by root under umask 077 so no user process can swap its content between
    /// the check and the install. Safe to single-quote: the validated name, the fixed commands
    /// and the daemon plist contain no single quote.
    /// The daemon is not loaded now (that would run it at once, under a live hold): launchd loads
    /// `/Library/LaunchDaemons` at the next boot, which is the only time it is meant to run.
    public static func installScript(for user: String) throws -> String {
        let line = try text(for: user).dropLast()
        let plist = try BootResetDaemon.plist(for: user)
        return [
            "umask 077",
            "t=$(/usr/bin/mktemp /tmp/agentwake-sudoers.XXXXXX) || exit 1",
            "/usr/bin/printf '%s\\n' '\(line)' > \"$t\" && /usr/sbin/visudo -cf \"$t\" && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(path)",
            "s=$?",
            "/bin/rm -f \"$t\"",
            "[ $s -eq 0 ] || exit $s",
            "t=$(/usr/bin/mktemp /tmp/agentwake-boot-reset.XXXXXX) || exit 1",
            "/usr/bin/printf '%s\\n' '\(plist)' > \"$t\" && /usr/bin/plutil -lint -s \"$t\" && /usr/bin/install -m 0644 -o root -g wheel \"$t\" \(BootResetDaemon.path)",
            "s=$?",
            "/bin/rm -f \"$t\"",
            "exit $s",
        ].joined(separator: "; ")
    }

    /// Root script that removes the rule and the boot-reset daemon. When AgentWake still owns
    /// `SleepDisabled = 1` it resets it in the same prompt, since without the rule the app could no
    /// longer do it.
    public static func removeScript(resetSleepDisabled: Bool) -> String {
        var steps: [String] = []
        if resetSleepDisabled { steps.append("/usr/bin/pmset -a disablesleep 0") }
        steps.append("/bin/rm -f \(path)")
        steps.append("/bin/rm -f \(BootResetDaemon.path)")
        return steps.joined(separator: "; ")
    }
}

/// `/Library/LaunchDaemons/com.agentwake.boot-reset.plist` (root:wheel, 0644, RunAtLoad, no
/// KeepAlive): at boot, when one of the real-mode ownership flags (`sleep-disabled-owned.*` or the
/// legacy `sleep-disabled-owned`) is left in the owner's support folder, a crash or a power cut
/// left our SleepDisabled = 1 behind; it runs `pmset -a disablesleep 0`, then removes the flags.
/// Without one of our flags it never touches SleepDisabled. The dry-run flags
/// (`sleep-disabled-owned-dry-run.*`) never match. The folder is a positional argument, checked
/// again by the fixed script to be `/Users/<valid name>/Library/Application Support/AgentWake`.
public enum BootResetDaemon {
    public static let label = "com.agentwake.boot-reset"
    public static let path = "/Library/LaunchDaemons/\(label).plist"

    /// The fixed `/bin/sh -c` program; `$1` is the support folder. No single quote, no
    /// interpolation: nothing in it comes from the user.
    public static let script = [
        "d=$1",
        "u=${d#/Users/}",
        "u=${u%%/*}",
        "case $u in \"\"|[!a-z_]*|*[!a-z0-9_-]*) exit 0;; esac",
        "[ \"$d\" = \"/Users/$u/Library/Application Support/AgentWake\" ] || exit 0",
        "found=",
        "for f in \"$d\"/sleep-disabled-owned \"$d\"/sleep-disabled-owned.*; do [ -f \"$f\" ] && found=1; done",
        "[ -n \"$found\" ] || exit 0",
        "/usr/bin/pmset -a disablesleep 0 || exit 1",
        "for f in \"$d\"/sleep-disabled-owned \"$d\"/sleep-disabled-owned.*; do [ -f \"$f\" ] && /bin/rm -f \"$f\"; done",
        "exit 0",
    ].joined(separator: "; ")

    /// The real-mode support folder of `user`.
    public static func supportFolder(for user: String) throws -> String {
        guard SudoersRule.isValidUserName(user) else { throw PowerControlError.invalidUserName(user) }
        return "/Users/\(user)/Library/Application Support/AgentWake"
    }

    /// The plist, one line of XML.
    public static func plist(for user: String) throws -> String {
        let folder = try supportFolder(for: user)
        let arguments = ["/bin/sh", "-c", script, "agentwake-boot-reset", folder]
            .map { "<string>\(xmlEscaped($0))</string>" }.joined()
        return #"<?xml version="1.0" encoding="UTF-8"?>"#
            + #"<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">"#
            + #"<plist version="1.0"><dict>"#
            + "<key>Label</key><string>\(label)</string>"
            + "<key>ProgramArguments</key><array>\(arguments)</array>"
            + "<key>RunAtLoad</key><true/>"
            + "</dict></plist>"
    }

    /// Read-only, for doctor.
    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: path) }

    static func xmlEscaped(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}

/// French text of the administrator dialog.
public enum PrivilegePromptWording {
    public static let install = "AgentWake veut autoriser le mode capot fermé et l’extinction automatique sans redemander votre mot de passe."
    public static let remove = "AgentWake veut retirer son autorisation du mode capot fermé et de l’extinction automatique."
}
