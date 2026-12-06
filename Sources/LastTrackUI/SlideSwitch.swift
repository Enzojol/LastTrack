import AppKit
import SwiftUI

/// The hardware slide switch of the board: a dark slot with a groove, an aluminium knob with grip
/// lines, OFF and ON printed under it. It never keeps its own value: the caller owns the truth,
/// and the knob shows what the caller says once a throw is over.
///
/// The knob travels in 180 ms with a small overshoot, computed from the motion clock, so a frame
/// of the throw can be drawn off screen. Reduce Motion moves it at once.
struct SlideSwitch: View {
    let isOn: Bool
    let label: String
    let value: String
    let onChange: @MainActor (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @GestureState private var drag: CGFloat?
    @State private var throwStart: (from: CGFloat, at: Date)?
    @State private var running = false

    static let width: CGFloat = 56
    static let slotWidth: CGFloat = 52
    static let slotHeight: CGFloat = 20
    static let knobWidth: CGFloat = 24
    static let knobHeight: CGFloat = 26
    static let offX: CGFloat = 2
    static let onX: CGFloat = 26

    /// The print under the slot. Silk-screen marks, the same in every language, like the units of
    /// the times; VoiceOver reads the switch's value instead.
    nonisolated static let offPrint = "OFF"
    nonisolated static let onPrint = "ON"

    private var target: CGFloat { isOn ? Self.onX : Self.offX }

    /// Knob position at `now`: under the finger while dragged, else on its way to the target.
    func knobX(now: Date) -> CGFloat {
        if let drag { return min(max(target + drag, Self.offX), Self.onX) }
        guard let start = throwStart, !reduceMotion else { return target }
        let progress = Motion.knobProgress(age: now.timeIntervalSince(start.at))
        return start.from + (target - start.from) * progress
    }

    var body: some View {
        VStack(spacing: 4) {
            TransientClock(running: running) { now in
                ZStack(alignment: .topLeading) {
                    slot
                    knob.offset(x: knobX(now: now), y: -3)
                }
                .frame(width: Self.slotWidth, height: Self.slotHeight, alignment: .topLeading)
            }
            HStack {
                Text(Self.offPrint).foregroundStyle(isOn ? Palette.printOff : Palette.print)
                Spacer(minLength: 0)
                Text(Self.onPrint).foregroundStyle(isOn ? Palette.print : Palette.printOff)
            }
            // The board prints these at 9 pt; 10 pt is the floor here.
            .font(Typeface.label.font(size: 10, weight: 600))
            .tracking(0.6)
            .frame(width: 48)
            .accessibilityHidden(true)
        }
        .frame(width: Self.width)
        .contentShape(Rectangle())
        .onChange(of: isOn) { _, _ in startThrow(from: nil) }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = value.translation.width }
                .onEnded { value in
                    let dragged = abs(value.translation.width) > 4
                    let position = min(max(target + value.translation.width, Self.offX), Self.onX)
                    let wanted = dragged ? position > (Self.offX + Self.onX) / 2 : !isOn
                    startThrow(from: position)
                    commit(wanted)
                }
        )
        .focusable()
        .onKeyPress(.space) { commit(!isOn); return .handled }
        .onKeyPress(.return) { commit(!isOn); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityAction { commit(!isOn) }
    }

    /// Starts the knob's travel from where it is drawn now (or from `position` after a drag).
    private func startThrow(from position: CGFloat?) {
        guard !reduceMotion, !staticRender else { return }
        let now = Date()
        let from: CGFloat = position ?? (throwStart.map { start in
            start.from + ((isOn ? Self.offX : Self.onX) - start.from) * Motion.knobProgress(age: now.timeIntervalSince(start.at))
        } ?? (isOn ? Self.offX : Self.onX))
        throwStart = (from, now)
        running = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Motion.settle))
            if let start = throwStart, Date().timeIntervalSince(start.at) >= Motion.settle - 0.01 { running = false }
        }
    }

    private func commit(_ target: Bool) {
        guard target != isOn else { return }
        if !staticRender {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        onChange(target)
    }

    private var slot: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Color(hex: 0x050607), Color(hex: 0x181A1D)], startPoint: .top, endPoint: .bottom))
            .overlay {
                // inset 0 2px 3px #000 and the 1 pt rim.
                shape.strokeBorder(Color.black, lineWidth: 1)
                shape.stroke(Color.black, lineWidth: 3).blur(radius: 1.5).offset(y: 1.5).clipShape(shape)
            }
            .overlay(alignment: .top) {
                // The groove the knob runs in.
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black)
                    .frame(height: 2)
                    .padding(.horizontal, 7)
                    .padding(.top, 9)
                    .shadow(color: .white.opacity(0.1), radius: 0, y: 1)
            }
            .background(shape.fill(Color.white.opacity(0.14)).offset(y: 1))
            .frame(width: Self.slotWidth, height: Self.slotHeight)
    }

    private var knob: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return shape
            .fill(LinearGradient(
                stops: [.init(color: Color(hex: 0xF6F7F8), location: 0), .init(color: Color(hex: 0xC1C5CA), location: 0.52),
                        .init(color: Color(hex: 0x9AA0A6), location: 1)],
                startPoint: .top, endPoint: .bottom))
            .overlay {
                // Grip: vertical lines, dark 1.5 pt then light 1 pt, every 4 pt.
                Canvas { context, size in
                    var x: CGFloat = 0
                    while x < size.width {
                        context.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(.black.opacity(0.38)))
                        context.fill(Path(CGRect(x: x + 1.5, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.65)))
                        x += 4
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .overlay(alignment: .top) {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [.init(color: .white, location: 0), .init(color: .clear, location: 0.08),
                                .init(color: .clear, location: 0.92), .init(color: .black.opacity(0.3), location: 1)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
            .overlay(shape.stroke(Color.black.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.75), radius: 2, y: 3)
            .frame(width: Self.knobWidth, height: Self.knobHeight)
    }
}

/// The pilot lamp beside a switch: teal or amber, dark when off. It answers a change with the
/// tube warm-up flicker.
struct PilotLamp: View {
    let level: Double
    let amber: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @State private var change: (from: Double, at: Date)?
    @State private var running = false

    func light(now: Date) -> Double {
        guard let change, !reduceMotion else { return level }
        let age = now.timeIntervalSince(change.at)
        if level > change.from {
            return change.from + (level - change.from) * Motion.lamp(isOn: true, age: age)
        }
        return level + (change.from - level) * Motion.lamp(isOn: false, age: age)
    }

    var body: some View {
        TransientClock(running: running) { now in
            LampFace(light: light(now: now), amber: amber)
        }
        .frame(width: 8, height: 8)
        .onChange(of: level) { old, _ in
            guard !reduceMotion, !staticRender else { return }
            change = (old, Date())
            running = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Motion.settle))
                if let change, Date().timeIntervalSince(change.at) >= Motion.settle - 0.01 { running = false }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The lamp at a given light: 7 pt, recessed when dark, a hot core and a halo when lit.
struct LampFace: View {
    let light: Double
    let amber: Bool

    var body: some View {
        let core = amber ? Palette.amberHot : Palette.vfdCore
        let ring = amber ? Palette.amber.opacity(0.5) : Palette.vfd.opacity(0.5)
        let halo = amber ? Color(hex: 0xFF961E, opacity: 0.75) : Color(hex: 0x20E2BA, opacity: 0.75)
        ZStack {
            Circle().fill(Palette.lampOff)
                .overlay(Circle().stroke(Color.black.opacity(0.8), lineWidth: 1).blur(radius: 0.5).offset(y: 0.5).clipShape(Circle()))
                .background(Circle().fill(Color.white.opacity(0.12)).offset(y: 1))
            Circle().fill(halo).frame(width: 11, height: 11).blur(radius: 3).opacity(light)
            Circle().fill(core).overlay(Circle().stroke(ring, lineWidth: 1)).opacity(light)
        }
        .frame(width: 7, height: 7)
    }
}
