import LastTrackCore
import Foundation

/// The NOPASSWD rule and the root scripts that install or remove it.
public enum SudoersRule {
    public static let path = LastTrackPaths.sudoersFile.path(percentEncoded: false)

    /// Commands the rule allows, verbatim. sudoers matches the argument list exactly, so any other
    /// pmset invocation still asks for a password. Nothing else is granted: the app never forces a
    /// shutdown. A rule installed by an earlier version also grants `/sbin/shutdown -h now`; it
    /// still counts as installed, because `privilegeStatus()` only asks sudo about the pmset write.
    /// `olderRuleGrantsShutdown()` finds it, the panel and doctor then ask for the permission to be
    /// reinstalled, and reinstalling writes the shorter line over it.
    public static let allowedCommands = [
        "/usr/bin/pmset -a disablesleep 0",
        "/usr/bin/pmset -a disablesleep 1",
    ]

    /// Longest login name the rule accepts.
    public static let maxUserNameLength = 255

    /// What sudoers reads as a user name unquoted and what stays inert inside the single-quoted root
    /// script: an ASCII letter or `_`, then ASCII letters, digits, `_`, `-` and `.`, at most
    /// `maxUserNameLength`. Checked on Unicode scalars so no look-alike or control character passes.
    /// A word of capitals, digits and `_` that starts with a capital is an alias to sudoers (`ALL`
    /// among them), and the alias keywords start their own kind of line, so both are refused.
    public static func isValidUserName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard let first = scalars.first, scalars.count <= maxUserNameLength else { return false }
        func isUpper(_ s: Unicode.Scalar) -> Bool { s.value >= 0x41 && s.value <= 0x5A }
        func isLower(_ s: Unicode.Scalar) -> Bool { s.value >= 0x61 && s.value <= 0x7A }
        func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 0x30 && s.value <= 0x39 }
        guard isUpper(first) || isLower(first) || first == "_" else { return false }
        guard scalars.dropFirst().allSatisfy({ isUpper($0) || isLower($0) || isDigit($0) || $0 == "_" || $0 == "-" || $0 == "." })
        else { return false }
        let aliasShaped = isUpper(first) && scalars.allSatisfy { isUpper($0) || isDigit($0) || $0 == "_" }
        return !aliasShaped && !reservedWords.contains(name)
    }

    private static let reservedWords: Set<String> = [
        "Defaults", "User_Alias", "Runas_Alias", "Host_Alias", "Cmnd_Alias", "Cmd_Alias",
    ]

    /// The file content, one line and a newline.
    public static func text(for user: String) throws -> String {
        guard isValidUserName(user) else { throw PowerControlError.invalidUserName(user) }
        return "\(user) ALL=(root) NOPASSWD: \(allowedCommands.joined(separator: ", "))\n"
    }

    /// Root script for the administrator prompt: the rule, then the boot-reset daemon for the
    /// support folder under `home`. Each temp file is created by root under umask 077 so no user
    /// process can swap its content between the check and the install. Safe to single-quote: the
    /// validated name, the fixed commands and the daemon plist (a validated home) contain no single
    /// quote. The daemon is not loaded now (that would run it at once, under a live hold): launchd
    /// loads `/Library/LaunchDaemons` at the next boot, which is the only time it is meant to run.
    public static func installScript(for user: String, home: String) throws -> String {
        let line = try text(for: user).dropLast()
        let plist = try BootResetDaemon.plist(home: home)
        return [
            "umask 077",
            "t=$(/usr/bin/mktemp /tmp/lasttrack-sudoers.XXXXXX) || exit 1",
            "/usr/bin/printf '%s\\n' '\(line)' > \"$t\" && /usr/sbin/visudo -cf \"$t\" && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(path)",
            "s=$?",
            "/bin/rm -f \"$t\"",
            "[ $s -eq 0 ] || exit $s",
            "t=$(/usr/bin/mktemp /tmp/lasttrack-boot-reset.XXXXXX) || exit 1",
            "/usr/bin/printf '%s\\n' '\(plist)' > \"$t\" && /usr/bin/plutil -lint -s \"$t\" && /usr/bin/install -m 0644 -o root -g wheel \"$t\" \(BootResetDaemon.path)",
            "s=$?",
            "/bin/rm -f \"$t\"",
            "exit $s",
        ].joined(separator: "; ")
    }

    /// Root script that removes the rule and the boot-reset daemon. When Last Track still owns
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

/// `/Library/LaunchDaemons/dev.lasttrack.boot-reset.plist` (root:wheel, 0644, RunAtLoad, no
/// KeepAlive): at boot, when one of the real-mode ownership flags (`sleep-disabled-owned.*` or the
/// legacy `sleep-disabled-owned`) is left in the owner's support folder, a crash or a power cut
/// left our SleepDisabled = 1 behind; it runs `pmset -a disablesleep 0`, then removes the flags.
/// Without one of our flags it never touches SleepDisabled. The dry-run flags
/// (`sleep-disabled-owned-dry-run.*`) never match. The folder is a positional argument, checked
/// again by the fixed script to be an absolute `<home>/Library/Application Support/LastTrack`
/// with no `.`, `..` or empty component.
public enum BootResetDaemon {
    public static let label = "dev.lasttrack.boot-reset"
    public static let path = "/Library/LaunchDaemons/\(label).plist"

    /// The fixed `/bin/sh -c` program; `$1` is the support folder. No single quote, no
    /// interpolation: nothing in it comes from the user.
    public static let script = (["d=$1"] + folderCheck + [
        "found=",
        "for f in \"$d\"/sleep-disabled-owned \"$d\"/sleep-disabled-owned.*; do [ -f \"$f\" ] && found=1; done",
        "[ -n \"$found\" ] || exit 0",
        "/usr/bin/pmset -a disablesleep 0 || exit 1",
        "for f in \"$d\"/sleep-disabled-owned \"$d\"/sleep-disabled-owned.*; do [ -f \"$f\" ] && /bin/rm -f \"$f\"; done",
        "exit 0",
    ]).joined(separator: "; ")

    /// The part of `script` that leaves at once unless `$d` has the form of a support folder.
    public static let folderCheck = [
        "case $d in /?*/Library/\"Application Support\"/LastTrack) ;; *) exit 0;; esac",
        "case $d in */./*|*/../*|*//*) exit 0;; esac",
    ]

    /// An absolute path with no `.`, `..` or empty component (one trailing `/` aside), no single
    /// quote (the plist is single-quoted in the root script) and no control character.
    public static func isValidHomeFolder(_ home: String) -> Bool {
        let trimmed = home.count > 1 && home.hasSuffix("/") ? String(home.dropLast()) : home
        guard trimmed.hasPrefix("/") else { return false }
        guard !trimmed.unicodeScalars.contains(where: { $0 == "'" || $0.properties.generalCategory == .control }) else {
            return false
        }
        let components = trimmed.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// The real-mode support folder under `home`, the owner's home folder.
    public static func supportFolder(home: String) throws -> String {
        guard isValidHomeFolder(home) else { throw PowerControlError.invalidHomeFolder(home) }
        let trimmed = home.hasSuffix("/") ? String(home.dropLast()) : home
        return "\(trimmed)/Library/Application Support/LastTrack"
    }

    /// The plist, one line of XML.
    public static func plist(home: String) throws -> String {
        let folder = try supportFolder(home: home)
        let arguments = ["/bin/sh", "-c", script, "lasttrack-boot-reset", folder]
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

/// Text of the administrator dialog, in the current language.
public enum PrivilegePromptWording {
    public static var install: String { L10n.current.installPrompt }
    public static var remove: String { L10n.current.removePrompt }
}
