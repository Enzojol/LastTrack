import LastTrackCore
import Foundation

/// Every external command LastTrackPower can run, in one place, so the argv is pinned by tests and
/// the dry-run log shows exactly what the system controller would have executed.
public enum PowerCommands {
    public static let sudo = "/usr/bin/sudo"
    public static let pmset = "/usr/bin/pmset"
    public static let osascript = "/usr/bin/osascript"
    public static let shell = "/bin/sh"
    /// Never run by the app; only named by the probes of an older rule.
    public static let shutdown = "/sbin/shutdown"

    /// `sudo -n` never prompts: without the sudoers rule it fails at once instead of hanging.
    public static func setSleepDisabled(_ disabled: Bool) -> ExternalCommand {
        ExternalCommand(sudo, ["-n", pmset, "-a", "disablesleep", disabled ? "1" : "0"], timeout: writeTimeout)
    }

    /// Deadline of the privilege probe: a hung sudo makes the rule `.unknown`, never `.missing`.
    public static let probeTimeout: TimeInterval = 5
    /// Deadline of a pmset write; the read-back then decides what happened.
    public static let writeTimeout: TimeInterval = 15
    /// Deadline of the SleepDisabled reset on the quit path, where the main thread waits.
    public static let quitTimeout: TimeInterval = 5

    /// Exit 0 when the NOPASSWD rule covers the write. Lists only; changes nothing.
    public static let privilegeCheck = ExternalCommand(sudo, ["-n", "-l", pmset, "-a", "disablesleep", "1"], timeout: probeTimeout)

    /// Exit 0 when a NOPASSWD entry covers `/sbin/shutdown -h now`, which the rule of earlier
    /// versions granted. Lists only; changes nothing.
    public static let olderRuleCheck = ExternalCommand(sudo, ["-n", "-l", shutdown, "-h", "now"], timeout: probeTimeout)
    /// The same question for `-r now`, which that rule never granted: exit 0 there too means a wider
    /// grant covers shutdown, one that reinstalling the permission would not remove.
    public static let widerShutdownCheck = ExternalCommand(sudo, ["-n", "-l", shutdown, "-r", "now"], timeout: probeTimeout)

    public static let sleepNow = ExternalCommand(pmset, ["sleepnow"])

    /// Fallback of the lock on lid close when the login framework's immediate-lock call cannot be
    /// resolved: the display sleeps (the password follows the owner's Lock Screen setting).
    public static let displaySleepNow = ExternalCommand(pmset, ["displaysleepnow"])

    /// The single administrator prompt. `shellScript` runs as root under `/bin/sh`.
    public static func administratorPrompt(shellScript: String, prompt: String) -> ExternalCommand {
        let source = "do shell script \(appleScriptLiteral(shellScript)) with prompt \(appleScriptLiteral(prompt)) with administrator privileges"
        // No deadline: the dialog stays open while the owner reads it.
        return ExternalCommand(osascript, ["-e", source], timeout: nil)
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

    /// Fixed script; the app pid (`$1`), the flag path (`$2`), the heartbeat path (`$3`) and the
    /// heartbeat limit in seconds (`$4`) arrive as positional parameters, never spliced into the
    /// text. Every 5 s it checks that the app is alive and that its heartbeat, touched on every
    /// tick while the app holds, is younger than the limit. Once the app is gone or frozen, it
    /// resets SleepDisabled only if the app still owned it (flag present), and clears the flag.
    ///
    /// A sleeping Mac runs neither the app's ticks nor this loop, so on wake the heartbeat is as
    /// old as the sleep. The script keeps the time of its own previous pass: a pass more than 30 s
    /// after it (the loop sleeps 5 s) is a wake, and the heartbeat's age is counted from that pass
    /// on, which gives the app the whole limit to tick again. The start counts the same way. Two
    /// stale readings one pass apart would not do: a waking app may need more than 5 s to tick.
    /// An unreadable heartbeat counts as old.
    public static let watchdogScript = """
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

    /// `$0` names the process in `ps` so the owner can spot it.
    public static let watchdogProcessName = "lasttrack-watchdog"

    /// A heartbeat older than this releases the hold of a frozen app. The app ticks every 2 s.
    public static let watchdogHeartbeatLimit: TimeInterval = 180

    public static func watchdog(appPID: Int32, ownershipFlag: URL, heartbeat: URL) -> ExternalCommand {
        ExternalCommand(shell, [
            "-c", watchdogScript, watchdogProcessName, String(appPID), ownershipFlag.path(percentEncoded: false),
            heartbeat.path(percentEncoded: false), String(Int(watchdogHeartbeatLimit)),
        ])
    }

    // MARK: Shutdown follow-up

    /// Fixed script of the detached follow-up started just before the graceful shutdown request.
    /// `$1` is the wait in seconds, `$2` the app bundle to reopen, `$3` the log file. It waits; if
    /// the Mac is still up and nobody touched the keyboard or mouse during the wait (HIDIdleTime,
    /// read-only), it puts the Mac to sleep and reopens Last Track. It never forces a power-off and
    /// never uses sudo. It traps nothing, so the real end of the session kills it.
    public static let shutdownFallbackScript = """
        /bin/sleep "$1"
        idle=$(/usr/sbin/ioreg -c IOHIDSystem -r -d 1 -k HIDIdleTime | /usr/bin/awk '/HIDIdleTime/ { print int($NF / 1000000000); exit }')
        stamp() { /bin/date -u +%Y-%m-%dT%H:%M:%SZ; }
        if [ -n "$idle" ] && [ "$idle" -lt "$1" ]; then
          echo "$(stamp) fallback helper: input ${idle} s ago, the owner is at the Mac, no sleep" >> "$3"
          exit 0
        fi
        echo "$(stamp) fallback helper: still up after $1 s, pmset sleepnow" >> "$3"
        /usr/bin/pmset sleepnow
        /usr/bin/open -g "$2"
        """

    /// `$0` of the follow-up, so `ps` shows it and the app can recognise it before signalling it.
    public static let shutdownFallbackProcessName = "lasttrack-shutdown-fallback"

    public static func shutdownFallback(delay: TimeInterval, appPath: String, logPath: String) -> ExternalCommand {
        ExternalCommand(shell, [
            "-c", shutdownFallbackScript, shutdownFallbackProcessName, String(Int(delay.rounded())), appPath, logPath,
        ])
    }
}

/// The file the watchdog reads to tell a frozen app from a working one
/// (`LastTrackPaths.sleepDisabledHeartbeat`).
public enum WatchdogHeartbeat {
    /// Sets its modification time to now, creating it (mode 0600) when missing. A heartbeat that
    /// cannot be written only makes the watchdog release sooner, so nothing is thrown.
    public static func touch(_ url: URL) {
        let path = url.path(percentEncoded: false)
        if utimes(path, nil) == 0 { return }
        FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
    }
}
