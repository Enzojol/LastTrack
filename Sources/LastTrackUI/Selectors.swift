import AppKit
import LastTrackCore
import SwiftUI

/// The two-position selector beside the end-action switch: a small slot with an aluminium knob
/// between two printed positions, SHUT DOWN on the left, SLEEP on the right, like the mode
/// selector of a tape deck. The selected position is printed bright, the other dim. It never keeps
/// its own value. Locked, it is printed dim and does not move (a countdown runs).
struct EndActionSelector: View {
    let action: EndAction
    let locked: Bool
    let onChange: @MainActor (EndAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @State private var throwStart: (from: CGFloat, at: Date)?
    @State private var running = false

    static let slotWidth: CGFloat = 30
    static let slotHeight: CGFloat = 12
    static let knobWidth: CGFloat = 13
    static let knobHeight: CGFloat = 15
    static let leftX: CGFloat = 1
    static let rightX: CGFloat = slotWidth - knobWidth - 1

    private var target: CGFloat { action == .shutdown ? Self.leftX : Self.rightX }

    func knobX(now: Date) -> CGFloat {
        guard let start = throwStart, !reduceMotion else { return target }
        return start.from + (target - start.from) * Motion.knobProgress(age: now.timeIntervalSince(start.at))
    }

    var body: some View {
        HStack(spacing: 7) {
            position(.shutdown)
            TransientClock(running: running) { now in
                ZStack(alignment: .topLeading) {
                    MiniSlot(width: Self.slotWidth, height: Self.slotHeight)
                    MiniKnob(width: Self.knobWidth, height: Self.knobHeight).offset(x: knobX(now: now), y: -1.5)
                }
                .frame(width: Self.slotWidth, height: Self.slotHeight, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .onTapGesture { select(action == .shutdown ? .sleep : .shutdown) }
            position(.sleep)
        }
        .opacity(locked ? 0.45 : 1)
        .allowsHitTesting(!locked)
        .onChange(of: action) { old, _ in startThrow(from: old == .shutdown ? Self.leftX : Self.rightX) }
        .focusable(!locked)
        .onKeyPress(.leftArrow) { select(.shutdown); return .handled }
        .onKeyPress(.rightArrow) { select(.sleep); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.current.endActionSelectorAccessibility)
        .accessibilityValue(L10n.current.endActionName(action))
        .accessibilityHint(locked ? L10n.current.endActionLocked : "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(.sleep)
            case .decrement: select(.shutdown)
            @unknown default: break
            }
        }
    }

    private func position(_ value: EndAction) -> some View {
        Text(L10n.current.endActionSelectorLabel(value))
            .font(Typeface.label.font(size: 10, weight: 600))
            .tracking(0.6)
            .foregroundStyle(value == action ? Palette.print : Palette.printOff)
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
            .onTapGesture { select(value) }
    }

    private func select(_ value: EndAction) {
        guard !locked, value != action else { return }
        if !staticRender { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        onChange(value)
    }

    private func startThrow(from position: CGFloat) {
        guard !reduceMotion, !staticRender else { return }
        throwStart = (position, Date())
        running = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Motion.settle))
            if let start = throwStart, Date().timeIntervalSince(start.at) >= Motion.settle - 0.01 { running = false }
        }
    }
}

/// The selector's slot: the switch slot at a smaller size.
struct MiniSlot: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)
        shape
            .fill(LinearGradient(colors: [Color(hex: 0x050607), Color(hex: 0x181A1D)], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(Color.black, lineWidth: 1)
                shape.stroke(Color.black, lineWidth: 2).blur(radius: 1).offset(y: 1).clipShape(shape)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 1).fill(Color.black).frame(height: 1.5).padding(.horizontal, 4)
            }
            .background(shape.fill(Color.white.opacity(0.14)).offset(y: 1))
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

/// The selector's knob: the switch knob at a smaller size, three grip lines.
struct MiniKnob: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        shape
            .fill(LinearGradient(
                stops: [.init(color: Color(hex: 0xF6F7F8), location: 0), .init(color: Color(hex: 0xC1C5CA), location: 0.52),
                        .init(color: Color(hex: 0x9AA0A6), location: 1)],
                startPoint: .top, endPoint: .bottom))
            .overlay {
                Canvas { context, size in
                    var x: CGFloat = 0
                    while x < size.width {
                        context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.38)))
                        context.fill(Path(CGRect(x: x + 1, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.65)))
                        x += 3
                    }
                }
                .padding(.horizontal, 3.5)
                .padding(.vertical, 3)
            }
            .overlay(shape.stroke(Color.black.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.7), radius: 1.5, y: 2)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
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
