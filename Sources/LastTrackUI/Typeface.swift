import CoreText
import Foundation
import LastTrackCore
import SwiftUI

/// The three bundled typefaces and their fallbacks.
///
/// The font files live in `Resources/Fonts` of the checkout and in `Contents/Resources/Fonts` of
/// the app bundle (copied by scripts/build-app.sh). They are registered for this process only,
/// once, by `registerBundledFonts()`. When a face is not registered (a test run, `swift run` from
/// outside a checkout), every call here returns a system face of the same size, so nothing breaks.
public enum Typeface {
    /// Dot-matrix display text: Doto, round dots.
    case dot
    /// Printed legends and labels: Barlow Semi Condensed.
    case label
    /// Printed wordmark: Michroma.
    case wide

    /// Family names as the font files declare them.
    var family: String {
        switch self {
        case .dot: "Doto"
        case .label: "Barlow Semi Condensed"
        case .wide: "Michroma"
        }
    }

    /// File names in the fonts folder, used to find the folder and in the tests.
    public static let fileNames = [
        "Doto-Variable.ttf", "BarlowSemiCondensed-Regular.ttf", "BarlowSemiCondensed-Medium.ttf",
        "BarlowSemiCondensed-SemiBold.ttf", "Michroma-Regular.ttf",
    ]

    private static let registered = Locked<Set<String>>([])
    private static let cache = Locked<[String: CTFont]>([:])

    // MARK: Registration

    /// Registers the fonts found next to the running code: the app bundle's `Resources/Fonts`,
    /// else, for `swift run` and the tests, the `Resources/Fonts` folder of the checkout the
    /// executable was built in. Returns the folder used, nil when none was found.
    @discardableResult
    public static func registerBundledFonts() -> URL? {
        guard let folder = locateFontsFolder() else { return nil }
        register(folder: folder)
        return folder
    }

    /// Registers every font file of `folder` for this process. Safe to call more than once.
    public static func register(folder: URL) {
        // Under the lock, so a second caller waits until the fonts can really be drawn.
        registered.withLock { done in
            for name in fileNames {
                let url = folder.appending(path: name)
                guard FileManager.default.fileExists(atPath: url.path), done.insert(url.path).inserted else { continue }
                var error: Unmanaged<CFError>?
                // A font already registered by an earlier call or another copy fails harmlessly.
                _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
        }
        cache.withLock { $0.removeAll() }
    }

    static func locateFontsFolder() -> URL? {
        let fileManager = FileManager.default
        if let resources = Bundle.main.resourceURL?.appending(path: "Fonts", directoryHint: .isDirectory),
            fileManager.fileExists(atPath: resources.appending(path: fileNames[0]).path)
        {
            return resources
        }
        // Outside a bundle: walk up from the executable to the checkout (.build/<triple>/<config>/).
        var folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<8 {
            guard let current = folder else { break }
            let candidate = current.appending(path: "Resources/Fonts", directoryHint: .isDirectory)
            if fileManager.fileExists(atPath: current.appending(path: "Package.swift").path),
                fileManager.fileExists(atPath: candidate.appending(path: fileNames[0]).path)
            {
                return candidate
            }
            folder = current.deletingLastPathComponent()
        }
        return nil
    }

    /// True when the face's family is registered and can be drawn.
    public var isAvailable: Bool {
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        return (CTFontCopyFamilyName(font) as String) == family
    }

    // MARK: Fonts

    /// The CoreText font at `size` and `weight` (100 to 900), nil when the face is not available.
    func ctFont(size: CGFloat, weight: Int) -> CTFont? {
        let key = "\(family)|\(size)|\(weight)"
        if let cached = Self.cache.withLock({ $0[key] }) { return cached }
        guard isAvailable else { return nil }
        var attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: family]
        switch self {
        case .dot:
            // Variable axes: weight, and full roundness, as the board sets `"ROND" 100`.
            attributes[kCTFontVariationAttribute] = [Self.axisWeight: Double(weight), Self.axisRoundness: 100.0]
        case .label:
            attributes[kCTFontStyleNameAttribute] = Self.barlowStyle(weight)
        case .wide:
            break
        }
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
        Self.cache.withLock { $0[key] = font }
        return font
    }

    private static let axisWeight = 0x7767_6874  // 'wght'
    private static let axisRoundness = 0x524F_4E44  // 'ROND'

    /// The three bundled cuts: 400, 500, 600 (bolder requests take the semibold).
    private static func barlowStyle(_ weight: Int) -> String {
        switch weight {
        case ..<450: "Regular"
        case ..<550: "Medium"
        default: "SemiBold"
        }
    }

    /// The SwiftUI font, or the system fallback of the same size when the face is missing.
    public func font(size: CGFloat, weight: Int = 400) -> Font {
        if let font = ctFont(size: size, weight: weight) { return Font(font) }
        return fallback(size: size, weight: weight)
    }

    /// System stand-ins: a monospaced face for the dot matrix, condensed system text for print.
    func fallback(size: CGFloat, weight: Int) -> Font {
        let swiftUIWeight: Font.Weight = switch weight {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        default: .heavy
        }
        switch self {
        case .dot: return .system(size: size, weight: swiftUIWeight, design: .monospaced)
        case .label: return .system(size: size, weight: swiftUIWeight).width(.condensed)
        case .wide: return .system(size: size, weight: swiftUIWeight).width(.expanded)
        }
    }

    // MARK: Coverage

    /// The characters of `text` the face has no glyph for (empty when the face is not available,
    /// since the fallback covers everything the system covers).
    public func missingCharacters(in text: String) -> [Character] {
        guard let font = ctFont(size: 14, weight: 700) else { return [] }
        return text.filter { character in
            var units = Array(String(character).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            let found = CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count)
            return !found || glyphs.contains(0)
        }
    }

    /// True when the face can draw every character of `text`.
    public func covers(_ text: String) -> Bool { missingCharacters(in: text).isEmpty }

    /// The font to set `text` in: this face when it has every glyph, else the system fallback for
    /// the whole string, so one line never mixes two faces (session names can hold anything).
    public func font(for text: String, size: CGFloat, weight: Int = 400) -> Font {
        covers(text) ? font(size: size, weight: weight) : fallback(size: size, weight: weight)
    }
}
