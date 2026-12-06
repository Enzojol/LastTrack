import LastTrackCore
import SwiftUI

/// The end-action choice, Shut Down or Sleep, as a small segmented picker. It never keeps its own
/// value: the caller owns the truth. Locked (a countdown runs), it is disabled and says why to
/// VoiceOver.
struct EndActionSelector: View {
    let action: EndAction
    let locked: Bool
    let onChange: @MainActor (EndAction) -> Void

    var body: some View {
        Picker(
            L10n.current.endActionSelectorAccessibility,
            selection: Binding(get: { action }, set: { if !locked, $0 != action { onChange($0) } })
        ) {
            ForEach([EndAction.shutdown, .sleep], id: \.self) { value in
                Text(L10n.current.endActionSelectorLabel(value)).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .disabled(locked)
        .accessibilityLabel(L10n.current.endActionSelectorAccessibility)
        .accessibilityValue(L10n.current.endActionName(action))
        .accessibilityHint(locked ? L10n.current.endActionLocked : "")
    }
}

/// A row of printed choices, each under its own small lamp, like the input selector of an amplifier:
/// the lamp of the chosen one is lit. Used where a setting has more than two words (the language).
struct SourceSelector<Value: Hashable>: View {
    let choices: [(value: Value, label: String)]
    let selected: Value
    let accessibilityLabel: String
    let onChange: @MainActor (Value) -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(choices, id: \.value) { choice in
                let isOn = choice.value == selected
                Button(action: { if !isOn { onChange(choice.value) } }) {
                    VStack(spacing: 5) {
                        LampFace(light: isOn ? 1 : 0, amber: false)
                        Text(choice.label)
                            .font(Typeface.label.font(size: 11, weight: 600))
                            .tracking(0.4)
                            .foregroundStyle(isOn ? Palette.print : Palette.printOff)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.label)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A small aluminium key with a drawn mark: minus, plus, up or down.
struct SmallKey: View {
    enum Mark { case minus, plus, up, down }

    let mark: Mark
    var width: CGFloat = 24
    var height: CGFloat = 20
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: { action() }) {
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                var path = Path()
                switch mark {
                case .minus:
                    path.addRect(CGRect(x: c.x - 4.5, y: c.y - 0.75, width: 9, height: 1.5))
                case .plus:
                    path.addRect(CGRect(x: c.x - 4.5, y: c.y - 0.75, width: 9, height: 1.5))
                    path.addRect(CGRect(x: c.x - 0.75, y: c.y - 4.5, width: 1.5, height: 9))
                case .up:
                    path.move(to: CGPoint(x: c.x - 4.5, y: c.y + 2.5))
                    path.addLine(to: CGPoint(x: c.x, y: c.y - 2.5))
                    path.addLine(to: CGPoint(x: c.x + 4.5, y: c.y + 2.5))
                    path.closeSubpath()
                case .down:
                    path.move(to: CGPoint(x: c.x - 4.5, y: c.y - 2.5))
                    path.addLine(to: CGPoint(x: c.x, y: c.y + 2.5))
                    path.addLine(to: CGPoint(x: c.x + 4.5, y: c.y - 2.5))
                    path.closeSubpath()
                }
                context.fill(path, with: .color(Color(hex: 0x23272B)))
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(SmallKeyStyle())
    }
}

/// The face of a small key: brushed aluminium, a 2 pt edge under it, travels 1 pt when pressed.
struct SmallKeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        configuration.label
            .background {
                shape.fill(LinearGradient(
                    stops: [.init(color: Color(hex: 0xF2F4F5), location: 0), .init(color: Color(hex: 0xC9CDD1), location: 0.5),
                            .init(color: Color(hex: 0xB1B6BB), location: 1)],
                    startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.7), lineWidth: 0.5))
                    .background {
                        shape.fill(Color(hex: 0x5B6268)).offset(y: pressed ? 0.5 : 2)
                        shape.stroke(Color.black, lineWidth: 1.5)
                    }
            }
            .offset(y: pressed && !reduceMotion ? 1 : 0)
            .animation(nil, value: pressed)
    }
}

/// A short readout in a small smoked window: a setting's value in dots.
struct Readout: View {
    let text: String
    var width: CGFloat = 86

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DisplayText(text: text, size: 13, weight: 700, blur: 4)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 8)
            .frame(width: width, height: 24)
            .background(DisplayGlass(finish: .graphite, radius: 5).equatable())
    }
}
