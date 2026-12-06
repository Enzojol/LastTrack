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
    static let caution = Color(nsColor: NSColor(name: "LastTrack.caution") { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let increased = appearance.bestMatch(from: [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]).map { $0 == .accessibilityHighContrastAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
        var orange = NSColor.systemOrange
        appearance.performAsCurrentDrawingAppearance {
            orange = NSColor.systemOrange.usingColorSpace(.sRGB) ?? .systemOrange
        }
        if dark { return orange }
        return orange.blended(withFraction: increased ? 0.35 : 0.25, of: .black) ?? orange
    })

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

    /// The countdown alert, its corner, its inner padding, and the transparent margin around it
    /// that holds its shadow.
    static let alertWidth: CGFloat = 380
    static let alertRadius: CGFloat = 28
    static let alertPadding: CGFloat = 22
    static let alertMargin: CGFloat = 28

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
    }
}

extension View {
    /// A quiet rounded fill while the pointer is over the view; never in a static render.
    func hoverFill(cornerRadius: CGFloat = Metrics.rowRadius) -> some View {
        modifier(HoverFill(cornerRadius: cornerRadius))
    }
}

private struct HoverFill: ViewModifier {
    let cornerRadius: CGFloat

    @State private var hovering = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Tone.quietFill(opaque: reduceTransparency))
                }
            }
            .onHover { hovering = $0 }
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
    /// A row or line that appears or leaves with a short fade and a small move; Reduce Motion keeps
    /// the fade only. Used wherever rows come and go, so every surface moves the same way.
    static var rowFade: AnyTransition {
        .modifier(active: RowFadeTransition(progress: 0), identity: RowFadeTransition(progress: 1))
    }
}

private struct RowFadeTransition: ViewModifier {
    let progress: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .offset(y: reduceMotion ? 0 : (1 - progress) * -6)
    }
}
