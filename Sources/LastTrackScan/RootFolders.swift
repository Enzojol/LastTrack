import Foundation

/// How a state folder named by another process's environment (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`)
/// or by the owner's settings is turned into a folder to read. Pure, tested.
enum RootFolders {
    /// `~` expanded against `home`, standardized, without a trailing slash; nil for a relative path
    /// or an empty one.
    static func normalized(_ raw: String, home: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = trimmed == "~" ? home : trimmed.hasPrefix("~/") ? home + trimmed.dropFirst(1) : trimmed
        guard expanded.hasPrefix("/") else { return nil }
        return SessionScanner.directoryPath(URL(filePath: (expanded as NSString).standardizingPath, directoryHint: .isDirectory))
    }

    /// The path with every link followed; the path itself when it does not exist.
    static func resolved(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Whether reading `path` would make macOS ask the owner for access: it lies in a guarded
    /// place or outside the home folder, as written or once its links are followed (a link under
    /// the home folder that leads into `~/Documents` is as guarded as `~/Documents`).
    static func isGuarded(_ path: String, home: String) -> Bool {
        if ProtectedFolders.isGuarded(path, home: home) { return true }
        guard let target = realpath(path, nil) else { return false }
        defer { free(target) }
        return ProtectedFolders.isGuarded(String(cString: target), home: resolved(home))
    }
}
