import AppKit
import SwiftUI

// The app's visual vocabulary: colours by meaning, sizes, type by role, and the few small views
// every surface uses.

/// Colours by meaning, all built on system colours so they follow Light, Dark and Increase
/// Contrast. Text uses the hierarchical styles (`.primary`, `.secondary`, `.tertiary`); controls
/// keep the user's accent colour. Every colour cue comes with a symbol or words.
enum Tone {
    /// Caution: armed, a countdown, a session waiting for you, a warning, a permission needed.
    /// System orange, deepened in Light so small words stay readable on a pale backdrop, and more
    /// under Increase Contrast.
    static let caution = Color(nsColor: cautionColor)

    /// The caution colour as a dynamic `NSColor`, which resolves in the appearance it is drawn in.
    static let cautionColor = NSColor(name: "LastTrack.caution") { appearance in
        let dark = isDark(appearance)
        let darkening = cautionDarkening(dark: dark, increasedContrast: wantsIncreasedContrast(appearance))
        let orange = systemOrange(in: appearance)
        return darkening == 0 ? orange : orange.blended(withFraction: darkening, of: .black) ?? orange
    }

    /// How much of black the caution orange takes: none in Dark, a quarter in Light and more
    /// under Increase Contrast, so small orange words keep their contrast on a pale backdrop.
    static func cautionDarkening(dark: Bool, increasedContrast: Bool) -> CGFloat {
        dark ? 0 : (increasedContrast ? 0.35 : 0.25)
    }

    /// The orange that sits behind white text, such as the alert's Cancel button. Deeper than
    /// `caution` until white on it reads at `cautionFillContrast`.
    static let cautionFill = Color(nsColor: cautionFillColor)

    /// The fill orange as a dynamic `NSColor`, resolved in the appearance it is drawn in.
    static let cautionFillColor = NSColor(name: "LastTrack.cautionFill") { appearance in
        let base = systemOrange(in: appearance)
        let rgb = cautionFillRGB(
            base: (red: Double(base.redComponent), green: Double(base.greenComponent), blue: Double(base.blueComponent)),
            increasedContrast: wantsIncreasedContrast(appearance))
        return NSColor(srgbRed: CGFloat(rgb.red), green: CGFloat(rgb.green), blue: CGFloat(rgb.blue), alpha: 1)
    }

    /// `base` taken toward black just far enough for white on it to reach the fill's contrast.
    static func cautionFillRGB(
        base: (red: Double, green: Double, blue: Double), increasedContrast: Bool
    ) -> (red: Double, green: Double, blue: Double) {
        let keep = 1 - cautionFillDarkening(base: base, contrast: cautionFillContrast(increasedContrast: increasedContrast))
        return (base.red * keep, base.green * keep, base.blue * keep)
    }

    /// The contrast against white that the fill must reach. 3:1 is the floor for large, bold button
    /// text; the rule aims at 3.3:1 because the glass draws a tint a shade lighter than the colour it
    /// is given. 4.5:1 under Increase Contrast.
    static func cautionFillContrast(increasedContrast: Bool) -> Double {
        increasedContrast ? 4.5 : 3.3
    }

    /// The smallest share of black, from 0 to 1, that `base` must take for white on it to reach
    /// `contrast` (the WCAG ratio): none when it already does.
    static func cautionFillDarkening(base: (red: Double, green: Double, blue: Double), contrast: Double) -> Double {
        func ratio(_ darkening: Double) -> Double {
            let keep = 1 - darkening
            let luminance = relativeLuminance(red: base.red * keep, green: base.green * keep, blue: base.blue * keep)
            return 1.05 / (luminance + 0.05)
        }
        if ratio(0) >= contrast { return 0 }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if ratio(middle) >= contrast { high = middle } else { low = middle }
        }
        return high
    }

    /// WCAG relative luminance of an sRGB colour, components from 0 to 1.
    static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Increase Contrast is on, read from the appearance and from the system setting: a dynamic
    /// colour is often handed a plain Aqua appearance even while the setting is on.
    static func wantsIncreasedContrast(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) != nil
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    /// The system orange as sRGB in `appearance`.
    static func systemOrange(in appearance: NSAppearance) -> NSColor {
        var orange = NSColor.systemOrange
        appearance.performAsCurrentDrawingAppearance {
            orange = NSColor.systemOrange.usingColorSpace(.sRGB) ?? .systemOrange
        }
        return orange
    }

    /// Text on a tinted fill such as `cautionFill`: white, set on the label itself.
    static let onFill = Color.white

    /// The activity bars while agents work: the label colour at full strength, as the headline beside
    /// them. The semantic `.primary` style resolves dim on a shape drawn over the panel's glass.
    static let activeBar = Color(nsColor: .labelColor)

    /// The activity bars at rest: the quietest label colour.
    static let restingBar = Color(nsColor: .tertiaryLabelColor)

    /// Working: the small status mark of a session at work, never text.
    static let working = Color(nsColor: .systemGreen)

    /// A quiet fill behind a hovered row or a small badge: translucent on the glass, opaque when
    /// `opaque` (Reduce Transparency), since our own translucent fills are ours to adapt.
    static func quietFill(opaque: Bool) -> Color {
        opaque ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : Color(nsColor: .quaternaryLabelColor)
    }

    /// The opaque stand-in for a glass surface (Reduce Transparency before macOS 26, static renders).
    static let opaqueSurface = Color(nsColor: .windowBackgroundColor)

    /// The hairline rim of a material surface before macOS 26.
    static let rim = Color(nsColor: .separatorColor)
}

/// Fixed sizes, in points.
enum Metrics {
    /// The menu-bar panel.
    static let panelWidth: CGFloat = 340
    /// Around the panel's content, and between its sections.
    static let panelPadding: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
    /// A session row's minimum height, and the indent of its children under the name.
    static let rowHeight: CGFloat = 28
    static let childIndent: CGFloat = 20
    /// The corner of a hovered row's fill.
    static let rowRadius: CGFloat = 8
    /// Past this height the agent list scrolls.
    static let listMaxHeight: CGFloat = 360

    /// The countdown alert, its corner and its inner padding.
    static let alertWidth: CGFloat = 380
    static let alertRadius: CGFloat = 28
    static let alertPadding: CGFloat = 22
    /// The alert's shadow, and the margin that holds all of it: twice the blur radius plus the
    /// offset, so the window's edge never cuts the shadow.
    static let alertShadowRadius: CGFloat = 14
    static let alertShadowOffset: CGFloat = 6
    static let alertMargin: CGFloat = 2 * alertShadowRadius + alertShadowOffset

    /// The Settings window.
    static let settingsWidth: CGFloat = 500
}

/// Type by role: the system font only, nothing under 10 pt, no light weights. Times, counters
/// and the countdown use digits of one width so they do not jitter as they change.
extension Font {
    /// The panel's headline, and the countdown alert's title.
    static let panelHeadline = Font.system(size: 15, weight: .semibold)
    /// The line under the headline.
    static let panelSubline = Font.system(size: 12)
    /// A session's name.
    static let rowName = Font.system(size: 13, weight: .medium)
    /// The quiet mark beside a name (tool, profile).
    static let rowMark = Font.system(size: 11)
    /// A session's elapsed time.
    static let rowTime = Font.system(size: 12).monospacedDigit()
    /// A child line under a session: subagent, note, "+ N more", and its time.
    static let childLine = Font.system(size: 12)
    /// A switch's title.
    static let switchTitle = Font.system(size: 13)
    /// A secondary line: a switch's state, a warning, a hint.
    static let detailLine = Font.system(size: 12)
    /// The footer's small print.
    static let footerLine = Font.system(size: 11)
    /// The word inside a badge.
    static let badgeLabel = Font.system(size: 11, weight: .medium)
    /// The countdown's seconds.
    static let countdownNumeral = Font.system(size: 76, weight: .semibold, design: .rounded).monospacedDigit()
    /// The line under the countdown.
    static let alertSubtitle = Font.system(size: 13)
}

/// A small capsule: a symbol, a word and an optional detail (a time left), on a quiet fill.
/// Orange for caution, secondary otherwise. Decorative for VoiceOver unless the caller says more.
struct BadgeCapsule: View {
    let symbol: String
    let text: String
    var detail: String? = nil
    var caution = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
            if let detail { Text(detail).monospacedDigit() }
        }
        .font(.badgeLabel)
        .lineLimit(1)
        .foregroundStyle(caution ? AnyShapeStyle(Tone.caution) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Tone.quietFill(opaque: reduceTransparency)))
    }
}

/// A warning: the orange triangle, then the words.
struct WarningLine: View {
    let text: String
    /// A longer sentence for the tooltip and the accessibility hint, when the line is a short one.
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Tone.caution)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.detailLine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(detail ?? "")
        .accessibilityHint(detail ?? "")
    }
}

/// A button that reads as a link inside a line of text: no bezel, the accent colour (orange for
/// caution), and a trailing chevron when it opens something. Drawn by SwiftUI, so it also shows
/// in static renders.
struct InlineActionStyle: ButtonStyle {
    var caution = false
    var chevron = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.label
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(caution ? AnyShapeStyle(Tone.caution) : AnyShapeStyle(.tint))
        .opacity(configuration.isPressed ? 0.6 : 1)
        .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == InlineActionStyle {
    /// `InlineActionStyle`: a link-like button, orange when `caution`, with a chevron when `chevron`.
    static func inlineAction(caution: Bool = false, chevron: Bool = false) -> InlineActionStyle {
        InlineActionStyle(caution: caution, chevron: chevron)
    }
}

extension AnyTransition {
    /// A row or line that appears or leaves, used wherever rows come and go so every surface moves
    /// the same way. It fades and moves 6 pt, and follows the animation of the change it is part of.
    /// Under Reduce Motion it only fades, on a short animation of its own: the change itself is not
    /// animated there, so the rows around it do not slide but take their places at once.
    static func rowFade(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(.easeInOut(duration: 0.2))
        }
        return .modifier(active: RowFadeTransition(progress: 0), identity: RowFadeTransition(progress: 1))
    }
}

private struct RowFadeTransition: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .offset(y: (1 - progress) * -6)
    }
}
