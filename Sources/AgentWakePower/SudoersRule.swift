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

    /// Root script for the administrator prompt. The temp file is created by root under umask 077
    /// so no user process can swap its content between the `visudo` check and the install.
    /// Safe to single-quote: the validated name and the fixed commands contain no quote.
    public static func installScript(for user: String) throws -> String {
        let line = try text(for: user).dropLast()
        return [
            "umask 077",
            "t=$(/usr/bin/mktemp /tmp/agentwake-sudoers.XXXXXX) || exit 1",
            "/usr/bin/printf '%s\\n' '\(line)' > \"$t\" && /usr/sbin/visudo -cf \"$t\" && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(path)",
            "s=$?",
            "/bin/rm -f \"$t\"",
            "exit $s",
        ].joined(separator: "; ")
    }

    /// Root script that removes the rule. When AgentWake still owns `SleepDisabled = 1` it resets it
    /// in the same prompt, since without the rule the app could no longer do it.
    public static func removeScript(resetSleepDisabled: Bool) -> String {
        var steps: [String] = []
        if resetSleepDisabled { steps.append("/usr/bin/pmset -a disablesleep 0") }
        steps.append("/bin/rm -f \(path)")
        return steps.joined(separator: "; ")
    }
}

/// French text of the administrator dialog.
public enum PrivilegePromptWording {
    public static let install = "AgentWake veut autoriser le mode capot fermé et l'extinction automatique sans redemander votre mot de passe."
    public static let remove = "AgentWake veut retirer son autorisation du mode capot fermé et de l'extinction automatique."
}
