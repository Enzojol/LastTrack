import LastTrackCore
import SwiftUI

/// The smoked display window: dark glass with a faint dot grid, a recessed edge, and the
/// reflection band across its upper part. Drawn once per size; nothing in it moves.
struct DisplayGlass: View, Equatable {
    let finish: Finish
    var radius: CGFloat = 10
    var tube: Tube = .green

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let outline = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
            context.clip(to: outline)

            // CSS radial-gradient(130% 90% at 50% 0%, #0c231f, #051211 55%, #030a0a).
            var glass = context
            glass.translateBy(x: size.width / 2, y: 0)
            glass.scaleBy(x: size.width * 1.3, y: size.height * 0.9)
            glass.fill(
                Path(CGRect(x: -1, y: 0, width: 2, height: 2)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: Color(hex: 0x0C231F), location: 0), .init(color: Color(hex: 0x051211), location: 0.55),
                        .init(color: Color(hex: 0x030A0A), location: 1),
                    ]),
                    center: .zero, startRadius: 0, endRadius: 1))

            // The dot grid of the tube: 1 pt dots every 4 pt at 4.5 %.
            var dots = Path()
            var y: CGFloat = 2
            while y < size.height {
                var x: CGFloat = 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                    x += 4
                }
                y += 4
            }
            context.fill(dots, with: .color(tube.base.opacity(0.045)))

            // Inner shadow from the top edge (inset 0 3px 10px #000) and the 1 pt black rim.
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black, radius: 5, x: 0, y: 3))
                layer.stroke(
                    Path(roundedRect: rect.insetBy(dx: -10, dy: -10), cornerRadius: radius + 10, style: .continuous),
                    with: .color(.black), lineWidth: 20)
            }
            context.stroke(outline, with: .color(.black), lineWidth: 2)
            context.fill(Path(CGRect(x: radius, y: size.height - 1, width: size.width - 2 * radius, height: 1)),
                         with: .color(.white.opacity(0.05)))

            // Reflection: linear-gradient(171deg, white 7.5 % up to 26 %, then nothing), and a
            // faint lift from the bottom.
            let angle = 171.0 * Double.pi / 180
            let dx = sin(angle), dy = -cos(angle)
            let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .white.opacity(0.075), location: 0), .init(color: .white.opacity(0.075), location: 0.26),
                        .init(color: .white.opacity(0), location: 0.264),
                    ]),
                    startPoint: CGPoint(x: center.x - dx * half, y: center.y - dy * half),
                    endPoint: CGPoint(x: center.x + dx * half, y: center.y + dy * half)))
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.03), .white.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: 0, y: size.height * 0.7)))
        }
        .background {
            // Outside the window: a light catch under it and a dark ring around it.
            shape.fill(finish.recessHighlight).offset(y: 1)
            shape.inset(by: -1.5).stroke(finish.recessRing, lineWidth: 3)
        }
    }
}

/// A lit legend above the display text ("AT WORK", "LID CLOSED"): a framed word that lights
/// when its state is active and stays faintly printed when not, so it shows what could light.
struct Legend: View {
    let text: String
    /// 0 unlit, 1 lit; values between come from the warm-up flicker.
    let light: Double
    var tube: Tube = .green
    /// Printed after the word as it is, not upper-cased ("1 h 59" for the manual hold).
    var detail: String? = nil

    @Environment(\.colorSchemeContrast) private var contrast

    private var printed: String {
        detail.map { "\(text.uppercased())  \($0)" } ?? text.uppercased()
    }

    var body: some View {
        let increased = contrast == .increased
        let shape = RoundedRectangle(cornerRadius: 2)
        Text(printed)
            .font(Typeface.label.font(size: 10.5, weight: 600))
            .tracking(0.95)
            .foregroundStyle(tube.base.opacity(increased ? 0.45 : 0.3))
            .overlay {
                Text(printed)
                    .font(Typeface.label.font(size: 10.5, weight: 600))
                    .tracking(0.95)
                    .foregroundStyle(tube.hot)
                    .glow(tube.glow, blur: 6)
                    .opacity(light)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.top, 3)
            .padding(.bottom, 2)
            .padding(.horizontal, 5)
            .overlay {
                shape.strokeBorder(tube.ghost(contrast), lineWidth: 1)
                shape.strokeBorder(tube.lit, lineWidth: 1).opacity(light)
            }
    }
}

/// Text on the display: dot-matrix face (or the fallback for a string it cannot draw), lit
/// colour and glow.
struct DisplayText: View {
    let text: String
    var size: CGFloat = 14
    var weight: Int = 700
    var color: Color = Palette.vfdHot
    var glowColor: Color = Palette.vfdGlow
    var blur: CGFloat = 5

    var body: some View {
        Text(text)
            .font(Typeface.dot.font(for: text, size: size, weight: weight))
            .foregroundStyle(color)
            .glow(glowColor, blur: blur)
    }
}
