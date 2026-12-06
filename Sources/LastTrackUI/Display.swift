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

/// Lays its children out left to right and wraps to a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Level bars: columns of dots, 2 wide and 8 high, lit from the bottom.
struct LevelBars: View {
    let levels: [Int]
    var tube: Tube = .green

    @Environment(\.colorSchemeContrast) private var contrast

    static let pitch: CGFloat = 3
    static let columnWidth: CGFloat = 6
    static let gap: CGFloat = 3
    static let rows = 8

    static func width(columns: Int) -> CGFloat {
        CGFloat(columns) * columnWidth + CGFloat(max(0, columns - 1)) * gap
    }

    var body: some View {
        let ghost = tube.ghost(contrast)
        Canvas { context, _ in
            var unlit = Path()
            var lit = Path()
            for (column, level) in levels.enumerated() {
                let x0 = CGFloat(column) * (Self.columnWidth + Self.gap)
                for row in 0..<Self.rows {
                    for dot in 0..<2 {
                        let center = CGPoint(x: x0 + Self.pitch / 2 + CGFloat(dot) * Self.pitch,
                                             y: CGFloat(Self.rows - row) * Self.pitch - Self.pitch / 2)
                        if row < level {
                            lit.addEllipse(in: CGRect(x: center.x - 1.05, y: center.y - 1.05, width: 2.1, height: 2.1))
                        } else {
                            unlit.addEllipse(in: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2))
                        }
                    }
                }
            }
            context.fill(unlit, with: .color(ghost))
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: tube.glow, radius: 1))
                layer.fill(lit, with: .color(tube.hot))
            }
        }
        .frame(width: Self.width(columns: levels.count), height: CGFloat(Self.rows) * Self.pitch)
        .accessibilityHidden(true)
    }
}

/// A row of 1 pt dots, the board's `1px dotted` rule.
struct DottedRule: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x: CGFloat = 0
            while x < size.width {
                path.addRect(CGRect(x: x, y: 0, width: 1, height: 1))
                x += 2
            }
            context.fill(path, with: .color(color))
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}

/// The play triangle of a working session.
struct PlayGlyph: View {
    var tube: Tube = .green

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            context.addFilter(.shadow(color: tube.glow, radius: 1.5))
            context.fill(path, with: .color(tube.hot))
        }
        .frame(width: 9, height: 10)
        .accessibilityHidden(true)
    }
}

/// Two amber bars: a session waiting for you is paused. They breathe while the popover is open.
struct PauseGlyph: View {
    let opacity: Double

    var body: some View {
        HStack(spacing: 3) {
            Rectangle().fill(Palette.amber).frame(width: 3)
            Rectangle().fill(Palette.amber).frame(width: 3)
        }
        .frame(width: 9, height: 10)
        .opacity(opacity)
        .accessibilityHidden(true)
    }
}

/// The dotted bracket that ties a child track to its session.
struct BracketGlyph: View {
    var tube: Tube = .green

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var y: CGFloat = 0
            while y < size.height {
                path.addRect(CGRect(x: 0, y: y, width: 1, height: 1))
                y += 2
            }
            var x: CGFloat = 2
            while x < size.width {
                path.addRect(CGRect(x: x, y: size.height - 1, width: 1, height: 1))
                x += 2
            }
            context.fill(path, with: .color(tube.dim))
        }
        .frame(width: 9, height: 8)
        .accessibilityHidden(true)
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
