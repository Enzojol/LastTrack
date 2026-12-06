import SwiftUI

/// What macOS draws around our surfaces, stood in for the review renders and the captures.
///
/// The menu-bar panel draws no background of its own: on macOS 26 the system puts it on the Liquid
/// Glass of the `MenuBarExtra` window, over whatever the desktop shows. A render of the bare view
/// would be text on nothing, so the review renders place it on a stage: a calm backdrop in place
/// of the wallpaper, and on it an opaque rounded rectangle in the window background colour, with
/// a hairline rim and a soft shadow, in place of the system's glass. The countdown alert draws its
/// own surface (`glassSurface`, which has its own opaque stand-in in a static render) and stands
/// on the same backdrop. Settings and the clock chooser sit on the plain window background, as in
/// their titled windows.
///
/// None of this is what a person sees: real glass blurs and tints what lies under it, and only
/// `LastTrackApp --capture-review`, on a Mac with a screen, shows it.
enum Stage {
    /// Backdrop shown on each side of a surface, in points.
    static let margin: CGFloat = 32
    /// The corner of the menu-bar window's stand-in, close to what macOS 26 draws.
    static let panelRadius: CGFloat = 16

    /// The menu-bar panel on its stand-in window, on the backdrop.
    @MainActor
    static func panel(_ content: some View) -> some View {
        panelWindow(content)
            .padding(margin)
            .background { StageBackdrop() }
    }

    /// The stand-in for the menu-bar window alone: `Metrics.panelWidth` wide like the panel, an
    /// opaque rounded rectangle with a hairline rim and a soft shadow.
    @MainActor
    static func panelWindow(_ content: some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
        return content
            .frame(width: Metrics.panelWidth)
            .clipShape(shape)
            .background {
                shape.fill(Tone.opaqueSurface)
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            }
            .overlay { shape.strokeBorder(Tone.rim, lineWidth: 0.5) }
    }

    /// The countdown alert, which draws its own surface and shadow, on the backdrop.
    @MainActor
    static func alert(_ content: some View) -> some View {
        content
            .padding(margin)
            .background { StageBackdrop() }
    }

    /// A window's content on the plain window background.
    @MainActor
    static func window(_ content: some View) -> some View {
        content.background(Tone.opaqueSurface)
    }
}

/// A calm stand-in for the desktop picture: a few soft colour fields over a gentle gradient, one
/// version for Light and one for Dark, drawn the same on every Mac. Real glass picks up colour
/// from what lies under it, so the fields have some colour, but no detail that would compete
/// with the surface on top.
///
/// These colours stand in for a wallpaper, never for the app's own: the app names its colours in
/// `Tone` only.
public struct StageBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        let dark = colorScheme == .dark
        GeometryReader { geometry in
            let side = max(geometry.size.width, geometry.size.height)
            ZStack {
                LinearGradient(
                    colors: dark ? [Self.rgb(0.07, 0.08, 0.15), Self.rgb(0.11, 0.07, 0.16)]
                        : [Self.rgb(0.86, 0.90, 0.97), Self.rgb(0.96, 0.91, 0.93)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(Array(Self.fields(dark: dark).enumerated()), id: \.offset) { _, field in
                    RadialGradient(
                        colors: [field.color.opacity(field.strength), field.color.opacity(0)],
                        center: field.center, startRadius: 0, endRadius: side * field.reach)
                }
            }
        }
    }

    private struct Field {
        let color: Color
        let center: UnitPoint
        let reach: CGFloat
        let strength: Double
    }

    private static func fields(dark: Bool) -> [Field] {
        dark
            ? [
                Field(color: rgb(0.27, 0.31, 0.68), center: UnitPoint(x: 0.15, y: 0.18), reach: 0.75, strength: 0.75),
                Field(color: rgb(0.50, 0.22, 0.48), center: UnitPoint(x: 0.92, y: 0.35), reach: 0.65, strength: 0.6),
                Field(color: rgb(0.10, 0.40, 0.44), center: UnitPoint(x: 0.25, y: 0.95), reach: 0.7, strength: 0.6),
                Field(color: rgb(0.55, 0.33, 0.16), center: UnitPoint(x: 0.95, y: 0.95), reach: 0.5, strength: 0.45),
            ]
            : [
                Field(color: rgb(0.55, 0.71, 0.97), center: UnitPoint(x: 0.12, y: 0.15), reach: 0.75, strength: 0.7),
                Field(color: rgb(0.80, 0.73, 0.96), center: UnitPoint(x: 0.95, y: 0.30), reach: 0.65, strength: 0.65),
                Field(color: rgb(0.70, 0.91, 0.82), center: UnitPoint(x: 0.15, y: 0.95), reach: 0.65, strength: 0.6),
                Field(color: rgb(0.99, 0.79, 0.63), center: UnitPoint(x: 0.92, y: 0.92), reach: 0.6, strength: 0.65),
            ]
    }

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(.sRGB, red: red, green: green, blue: blue)
    }
}
