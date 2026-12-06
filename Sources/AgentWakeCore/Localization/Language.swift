import Foundation
import Synchronization

/// The languages AgentWake speaks. English is the base; French is complete.
///
/// # Which language is used
/// Once per process (`bootstrap()`), the first of these that names a supported language wins:
/// 1. the `AGENTWAKE_LANGUAGE` environment variable (`en`, `fr`, or a full identifier such as
///    `fr-CA`);
/// 2. the `language` key in the app's preferences domain (`defaults write com.agentwake.app
///    language fr`), read by the app and the CLI alike;
/// 3. the user's preferred languages, in order (the app's own `AppleLanguages`, which System
///    Settings writes for a per-app language, then the system list);
/// 4. English.
/// Any other value (`system`, empty, an unsupported language) is skipped.
///
/// Machine output never depends on it: JSON keys, state codes and log lines stay as they are, and
/// the control socket answers in English unless a request names another language.
///
/// # Adding a language
/// 1. Copy `English.swift` in this folder to `<Language>.swift`, rename the type, and translate
///    every member (plural rules and typography live in that file too; see `French.swift`).
/// 2. Add a case to `Language` below, its raw value the ISO 639-1 code, and return the new type
///    from `strings`.
/// The build fails until every string is translated (the protocol has no default
/// implementations, and there must never be any), and `LocalizationTests` fails on an empty
/// string. Nothing else needs to change: resolution, the CLI and the tests iterate `allCases`.
public enum Language: String, CaseIterable, Codable, Sendable {
    case english = "en"
    case french = "fr"

    /// Every user-facing string in this language.
    public var strings: any Localization {
        switch self {
        case .english: English()
        case .french: French()
        }
    }

    /// `en`, `en-US`, `fr_FR`, `FR`... Nil for anything that is not a supported language.
    public init?(identifier: String) {
        let code = identifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "." || $0 == "@" })
            .first
        guard let code, let language = Language(rawValue: String(code)) else { return nil }
        self = language
    }

    // MARK: Resolution

    /// Environment variable that overrides everything else.
    public static let environmentKey = "AGENTWAKE_LANGUAGE"
    /// Preference key in the app's domain, shared by the app and the CLI.
    public static let defaultsKey = "language"

    /// The rule above, pure so it can be tested.
    public static func resolve(environment: [String: String], preference: String?, preferredLanguages: [String]) -> Language {
        if let raw = environment[environmentKey], let language = Language(identifier: raw) { return language }
        if let preference, let language = Language(identifier: preference) { return language }
        for identifier in preferredLanguages {
            if let language = Language(identifier: identifier) { return language }
        }
        return .english
    }

    /// The rule applied to this process: its environment, the app's preferences domain (`.standard`
    /// inside the app bundle, which the installed CLI symlink also resolves to) and the user's
    /// preferred languages.
    public static func resolveForProcess(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        mainBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> Language {
        // Foundation refuses a suite named after the main bundle: it is `.standard` then.
        let defaults = mainBundleIdentifier == AgentWakeVersion.bundleIdentifier
            ? UserDefaults.standard : UserDefaults(suiteName: AgentWakeVersion.bundleIdentifier) ?? .standard
        // A suite also searches the global domain, so this is the app's own list or the system's.
        let preferred = defaults.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
        return resolve(environment: environment, preference: defaults.string(forKey: defaultsKey), preferredLanguages: preferred)
    }

    /// Sets the process language from `resolveForProcess()`. Called first thing by both executables.
    @discardableResult
    public static func bootstrap() -> Language {
        let language = resolveForProcess()
        setProcessLanguage(language)
        return language
    }

    // MARK: Current language

    private static let process = Mutex<Language>(.english)

    /// Set by `withLanguage` for the work it wraps (a CLI run, a control reply, a test).
    @TaskLocal static var scoped: Language?

    /// The language strings are produced in right now: the scoped one, else the process one
    /// (English until `bootstrap()` runs, so tests are deterministic).
    public static var current: Language {
        scoped ?? process.withLock { $0 }
    }

    public static func setProcessLanguage(_ language: Language) {
        process.withLock { $0 = language }
    }

    /// Runs `body` with `language` as the current one. Synchronous on purpose where the app uses it:
    /// nothing started inside may outlive the reply it builds.
    public static func withLanguage<T>(_ language: Language, _ body: () throws -> T) rethrows -> T {
        try $scoped.withValue(language, operation: body)
    }

    /// Async variant, for tests and the CLI.
    public static func withLanguage<T>(
        _ language: Language, isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> T
    ) async rethrows -> T {
        try await $scoped.withValue(language, operation: body, isolation: isolation)
    }
}

/// Shorthand for the strings of the current language.
public enum L10n {
    public static var current: any Localization { Language.current.strings }
}
