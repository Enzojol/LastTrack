import LastTrackCore
import SwiftUI

extension Color {
    /// `Color(hex: 0x5BF2D4)`, sRGB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The front panel's colours, taken from the art-direction board ("Auto Standby"): a smoked
/// vacuum-fluorescent display in blue-green, amber for armed and waiting only, an aluminium or
/// graphite plate, a black control strip with white print.
enum Palette {
    // Display. The same in both appearances: a lit tube does not care about the room.
    static let smoke = Color(hex: 0x04100F)
    static let vfd = Color(hex: 0x5BF2D4)
    static let vfdHot = Color(hex: 0xA6FBE9)
    static let vfdCore = Color(hex: 0xD4FFF6)
    static let vfdDim = Color(hex: 0x5BF2D4, opacity: 0.74)
    static let vfdGlow = Color(hex: 0x20E2BA, opacity: 0.55)
    static let amber = Color(hex: 0xFFB340)
    static let amberHot = Color(hex: 0xFFD08A)
    static let amberCore = Color(hex: 0xFFF0D4)
    static let amberDim = Color(hex: 0xFFB340, opacity: 0.74)
    static let amberGlow = Color(hex: 0xFF961E, opacity: 0.55)

    // Plate and print.
    static let ink = Color(hex: 0x181B1F)
    static let print = Color(hex: 0xF2F5F4)
    static let print2 = Color(hex: 0xA3ACB0)
    /// The switch print that is not selected.
    static let printOff = Color(hex: 0x5F686D)
    static let lampOff = Color(hex: 0x1A2523)
}

/// One colour family of the display: blue-green, or amber for the countdown.
struct Tube: Equatable {
    var lit: Color
    var hot: Color
    var core: Color
    var dim: Color
    var glow: Color
    /// Base hue, for the ghost segments, dots and rules at low opacity.
    var base: Color

    static let green = Tube(
        lit: Palette.vfd, hot: Palette.vfdHot, core: Palette.vfdCore, dim: Palette.vfdDim, glow: Palette.vfdGlow,
        base: Palette.vfd)
    static let amber = Tube(
        lit: Palette.amber, hot: Palette.amberHot, core: Palette.amberCore, dim: Palette.amberDim,
        glow: Palette.amberGlow, base: Palette.amber)

    /// Unlit segments and legend frames: 13 % on the board, 18 % with Increase Contrast.
    func ghost(_ contrast: ColorSchemeContrast) -> Color { base.opacity(contrast == .increased ? 0.2 : 0.13) }
}

/// The plate finish: brushed aluminium in Light, graphite in Dark. Only the plate and the ink
/// printed on it change; the display and the control strip are the same in both.
enum Finish: Equatable {
    case silver
    case graphite

    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .graphite : .silver
    }

    var gradient: [Gradient.Stop] {
        switch self {
        case .silver:
            [.init(color: Color(hex: 0xECEEF0), location: 0), .init(color: Color(hex: 0xD0D4D8), location: 0.42),
             .init(color: Color(hex: 0xBEC3C8), location: 1)]
        case .graphite:
            [.init(color: Color(hex: 0x3B3F44), location: 0), .init(color: Color(hex: 0x27292D), location: 0.55),
             .init(color: Color(hex: 0x1F2124), location: 1)]
        }
    }

    /// Footer print on the plate.
    var ink: Color { self == .silver ? Palette.ink : Color(hex: 0xDFE6E4) }
    /// Amber printed on the plate itself (the board never prints amber on aluminium: a darker
    /// amber keeps 4.5:1 on the light plate).
    var warningInk: Color { self == .silver ? Color(hex: 0x8A4B00) : Palette.amber }
    /// Top edge highlight of the plate.
    var edgeHighlight: Color { self == .silver ? .white : .white.opacity(0.18) }
    var edgeShadow: Color { self == .silver ? .black.opacity(0.28) : .black }
    /// The light catch under a recessed window (the display, the control strip).
    var recessHighlight: Color { self == .silver ? .white.opacity(0.75) : .white.opacity(0.12) }
    var recessRing: Color { self == .silver ? .black.opacity(0.3) : .black.opacity(0.45) }
}

extension EnvironmentValues {
    /// True while drawing for `ImageRenderer`: no live material, no menu control, no window probe.
    @Entry var staticRender = false
}

/// Brushed plate: the finish's gradient, horizontal brushing lines and a soft diagonal sheen.
/// Increase Contrast drops the brushing, as the board's notes ask.
struct Plate: View, Equatable {
    let finish: Finish
    let increasedContrast: Bool

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(rect),
                with: .linearGradient(Gradient(stops: finish.gradient), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if !increasedContrast {
                // CSS: repeating 0deg gradient; silver 5 px period, graphite 4 px.
                let period: CGFloat = finish == .silver ? 5 : 4
                let light = finish == .silver ? Color.white.opacity(0.24) : Color.white.opacity(0.05)
                let dark = finish == .silver ? Color(hex: 0x28323C, opacity: 0.05) : Color.black.opacity(0.09)
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(light))
                    context.fill(Path(CGRect(x: 0, y: y + 1, width: size.width, height: 1)), with: .color(dark))
                    if finish == .silver {
                        context.fill(Path(CGRect(x: 0, y: y + 3, width: size.width, height: 2)),
                                     with: .color(Color(hex: 0x28323C, opacity: 0.035)))
                    }
                    y += period
                }
            }
            // The sheen: CSS linear-gradient(100deg, transparent 18%, white 36%, transparent 54%).
            let sheen = finish == .silver ? 0.3 : 0.07
            let angle = 100.0 * Double.pi / 180
            let dx = sin(angle), dy = -cos(angle)
            let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .white.opacity(0), location: 0.18), .init(color: .white.opacity(sheen), location: 0.36),
                        .init(color: .white.opacity(0), location: 0.54),
                    ]),
                    startPoint: CGPoint(x: center.x - dx * half, y: center.y - dy * half),
                    endPoint: CGPoint(x: center.x + dx * half, y: center.y + dy * half)))
            // Edge light: 1 pt highlight on top, 1 pt shade at the bottom.
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(finish.edgeHighlight))
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(finish.edgeShadow))
        }
    }
}

/// The black strip that holds the switches and the countdown's key well.
struct StripBackground: View, Equatable {
    let finish: Finish
    var radius: CGFloat = 11

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(LinearGradient(colors: [Color(hex: 0x1D1F22), Color(hex: 0x131517)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [.init(color: .white.opacity(0.09), location: 0), .init(color: .clear, location: 0.1),
                                .init(color: .clear, location: 0.9), .init(color: .black, location: 1)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
            .background {
                // CSS: 0 1px 0 light catch, 0 0 0 1px dark ring.
                shape.fill(finish == .silver ? Color.white.opacity(0.5) : Color.white.opacity(0.1)).offset(y: 1)
                shape.stroke(finish == .silver ? Color.black.opacity(0.5) : .black, lineWidth: 2)
            }
    }
}

/// Small helper: glow under lit display text, as CSS `text-shadow: 0 0 <blur> <glow>`. The CSS
/// blur is about twice SwiftUI's shadow radius.
extension View {
    func glow(_ color: Color, blur: CGFloat, active: Bool = true) -> some View {
        shadow(color: active ? color : .clear, radius: blur / 2)
    }
}
