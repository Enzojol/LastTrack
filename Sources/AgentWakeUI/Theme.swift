import AgentWakeCore
import SwiftUI

/// The whole palette: warm-black ground, ivory text in three strengths, one sodium amber.
enum Palette {
    static let amber = Color(red: 1.0, green: 0.69, blue: 0.20)
    static let amberDeep = Color(red: 0.86, green: 0.50, blue: 0.08)
    /// Opaque stand-in for the popover material, used when rendering off screen.
    static let backdrop = Color(red: 0.085, green: 0.08, blue: 0.075)
    static let primary = Color(red: 0.96, green: 0.94, blue: 0.90)
    static let secondary = Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.76)
    static let tertiary = Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.60)
    static let hairline = Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.10)
    static let trackOff = Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.14)
    /// Text drawn on top of an amber fill.
    static let onAmber = Color(red: 0.14, green: 0.09, blue: 0.02)
}

extension EnvironmentValues {
    /// True while drawing for `ImageRenderer`: no live material, no menu control.
    @Entry var staticRender = false
}

/// Text where every run of digits is set in a monospaced face and the rest in the system font.
func numericText(_ string: String, size: CGFloat, weight: Font.Weight = .regular) -> Text {
    var attributed = AttributedString(string)
    attributed.font = .system(size: size, weight: weight)
    let digits = Font.system(size: size, weight: weight, design: .monospaced)
    let characters = attributed.characters
    for index in characters.indices where characters[index].isNumber {
        attributed[index..<characters.index(after: index)].font = digits
    }
    return Text(attributed)
}

/// Elapsed time, ticking with the surrounding timeline.
func elapsedText(since start: Date, now: Date, size: CGFloat, weight: Font.Weight = .medium) -> Text {
    Text(ElapsedFormatter.string(from: start, to: now))
        .font(.system(size: size, weight: weight, design: .monospaced))
}

/// Small stamped uppercase label followed by a hairline, like a rule on a time card.
struct SectionLabel: View {
    let title: String
    /// A stamp at the far end of the rule, e.g. the simulation marker.
    var stamp: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(Palette.tertiary)
                .fixedSize()
            Rectangle().fill(Palette.hairline).frame(height: 1)
            if let stamp {
                Text(stamp)
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Palette.amber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.amber.opacity(0.7), lineWidth: 1))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stamp == nil ? title.lowercased() : "\(title.lowercased()), mode simulation")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Dark ground shared by the popover and the countdown panel.
struct Backdrop: View {
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        if staticRender {
            Palette.backdrop
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Palette.backdrop.opacity(0.45)
            }
        }
    }
}
