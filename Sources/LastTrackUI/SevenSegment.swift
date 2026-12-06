import SwiftUI

/// Seven-segment digits drawn in code, after the board's SVG: each digit is a 10 x 15 grid with
/// hexagonal segments, slanted 4 degrees, every unlit segment still faintly visible (a "ghost 8").
enum SevenSegment {
    enum Segment: CaseIterable {
        case a, b, c, d, e, f, g
    }

    /// Lit segments per character; anything else shows a ghost 8.
    static func segments(for character: Character) -> Set<Segment> {
        switch character {
        case "0": [.a, .b, .c, .d, .e, .f]
        case "1": [.b, .c]
        case "2": [.a, .b, .d, .e, .g]
        case "3": [.a, .b, .c, .d, .g]
        case "4": [.b, .c, .f, .g]
        case "5": [.a, .c, .d, .f, .g]
        case "6": [.a, .c, .d, .e, .f, .g]
        case "7": [.a, .b, .c]
        case "8": Set(Segment.allCases)
        case "9": [.a, .b, .c, .d, .f, .g]
        case "-": [.g]
        default: []
        }
    }

    /// Board geometry: H(x, y, l) and V(x, y, l) hexagons in the digit's 10 x 15 grid.
    static func polygon(_ segment: Segment) -> [CGPoint] {
        func h(_ x: CGFloat, _ y: CGFloat, _ l: CGFloat) -> [CGPoint] {
            [.init(x: x, y: y), .init(x: x + 1, y: y - 1), .init(x: x + l - 1, y: y - 1), .init(x: x + l, y: y),
             .init(x: x + l - 1, y: y + 1), .init(x: x + 1, y: y + 1)]
        }
        func v(_ x: CGFloat, _ y: CGFloat, _ l: CGFloat) -> [CGPoint] {
            [.init(x: x, y: y), .init(x: x + 1, y: y + 1), .init(x: x + 1, y: y + l - 1), .init(x: x, y: y + l),
             .init(x: x - 1, y: y + l - 1), .init(x: x - 1, y: y + 1)]
        }
        switch segment {
        case .a: return h(1.2, 1, 5.6)
        case .g: return h(1.2, 7, 5.6)
        case .d: return h(1.2, 13, 5.6)
        case .f: return v(1, 1.6, 4.8)
        case .b: return v(7, 1.6, 4.8)
        case .e: return v(1, 7.6, 4.8)
        case .c: return v(7, 7.6, 4.8)
        }
    }

    /// Width of a digit `height` tall (the board's 8:14 box).
    static func width(height: CGFloat) -> CGFloat { height * 0.5714 }

    /// Where the lowest segment ends, from the top of the box: unit text sits on this line.
    static func inkBottom(height: CGFloat) -> CGFloat { height * 0.9 }

    /// The path of `segment` in a box `height` tall: viewBox (-1, -0.5, 10, 15) fitted to the
    /// width and centred, then slanted 4 degrees forward about the centre.
    static func path(_ segment: Segment, height: CGFloat) -> Path {
        let width = width(height: height)
        let unit = width / 10
        let top = (height - 15 * unit) / 2
        let slant = tan(4 * CGFloat.pi / 180)
        let points = polygon(segment).map { point -> CGPoint in
            let x = (point.x + 1) * unit
            let y = (point.y + 0.5) * unit + top
            return CGPoint(x: x - slant * (y - height / 2), y: y)
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

/// One digit. `brightness` gives each segment's light from 0 (ghost only) to 1.
struct SegmentDigit: View {
    let brightness: [SevenSegment.Segment: Double]
    let height: CGFloat
    let tube: Tube
    let ghost: Color

    var body: some View {
        Canvas { context, size in
            let stroke = StrokeStyle(lineWidth: SevenSegment.width(height: height) / 10 * 0.5, lineJoin: .round)
            for segment in SevenSegment.Segment.allCases {
                let path = SevenSegment.path(segment, height: height)
                context.fill(path, with: .color(ghost))
                context.stroke(path, with: .color(ghost), style: stroke)
            }
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: tube.glow, radius: height > 40 ? 4 : 1.6))
                for segment in SevenSegment.Segment.allCases {
                    let light = brightness[segment] ?? 0
                    guard light > 0.01 else { continue }
                    let path = SevenSegment.path(segment, height: height)
                    layer.fill(path, with: .color(tube.hot.opacity(light)))
                    layer.stroke(path, with: .color(tube.hot.opacity(light)), style: stroke)
                }
            }
        }
        .frame(width: SevenSegment.width(height: height), height: height)
    }
}

/// A duration as the board draws it: digits in seven segments, words ("s", "min", "h") in small
/// dot-matrix text. A digit that just changed keeps a short afterglow of its old segments.
struct SegmentTime: View {
    let text: String
    /// What it showed before its last change, and how long ago that was.
    var previous: String?
    var age: TimeInterval = .infinity
    let height: CGFloat
    let unitSize: CGFloat
    var tube: Tube = .green
    var digitGap: CGFloat?
    var unitGap: CGFloat?

    @Environment(\.colorSchemeContrast) private var contrast

    enum Token: Equatable {
        case digits(String)
        case word(String)
    }

    /// "1 h 04" -> digits 1, word h, digits 04. Spaces only separate.
    nonisolated static func tokens(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var currentIsDigits = false
        func flush() {
            guard !current.isEmpty else { return }
            tokens.append(currentIsDigits ? .digits(current) : .word(current))
            current = ""
        }
        for character in text {
            if character.isWhitespace {
                flush()
                continue
            }
            let isDigit = character.isNumber || character == "-"
            if !current.isEmpty, isDigit != currentIsDigits { flush() }
            currentIsDigits = isDigit
            current.append(character)
        }
        flush()
        return tokens
    }

    /// Same layout (same groups of the same lengths): the afterglow can map digit to digit.
    nonisolated static func sameShape(_ lhs: [Token], _ rhs: [Token]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { pair in
            switch pair {
            case (.digits(let a), .digits(let b)): a.count == b.count
            case (.word(let a), .word(let b)): a == b
            default: false
            }
        }
    }

    var body: some View {
        let tokens = Self.tokens(text)
        let before = previous.map(Self.tokens).flatMap { Self.sameShape($0, tokens) ? $0 : nil }
        HStack(alignment: .lastTextBaseline, spacing: unitGap ?? max(4, height * 0.3)) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { index, token in
                switch token {
                case .digits(let digits):
                    let old: String? = if case .digits(let value)? = before?[index] { value } else { nil }
                    digitGroup(digits, old: old)
                case .word(let word):
                    Text(word)
                        .font(Typeface.dot.font(size: unitSize, weight: 600))
                        .foregroundStyle(tube.dim)
                        .glow(tube.glow, blur: 4)
                        .fixedSize()
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func digitGroup(_ digits: String, old: String?) -> some View {
        let characters = Array(digits)
        let oldCharacters = old.map(Array.init)
        return HStack(spacing: digitGap ?? max(2, (height * 0.2).rounded())) {
            ForEach(Array(characters.enumerated()), id: \.offset) { index, character in
                let lit = SevenSegment.segments(for: character)
                let was = oldCharacters.map { SevenSegment.segments(for: $0[index]) } ?? lit
                SegmentDigit(
                    brightness: Dictionary(uniqueKeysWithValues: SevenSegment.Segment.allCases.map { segment in
                        (segment, Motion.phosphor(wasOn: was.contains(segment), isOn: lit.contains(segment), age: age))
                    }),
                    height: height, tube: tube, ghost: tube.ghost(contrast))
            }
        }
        .alignmentGuide(.lastTextBaseline) { _ in SevenSegment.inkBottom(height: height) }
    }
}
