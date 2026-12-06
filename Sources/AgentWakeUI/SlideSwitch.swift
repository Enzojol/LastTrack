import AppKit
import SwiftUI

/// A large slider switch with a physical thumb: it stretches under the finger, follows a drag and
/// settles with a spring. It never keeps its own value, the caller owns the truth.
struct SlideSwitch: View {
    let isOn: Bool
    /// On, but not holding anything right now: drawn with a muted amber.
    var dimmed = false
    let label: String
    let value: String
    let onChange: @MainActor (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @GestureState private var press = Press()

    private struct Press: Equatable {
        var active = false
        var dx: CGFloat = 0
    }

    private let trackWidth: CGFloat = 58
    private let trackHeight: CGFloat = 34
    private let inset: CGFloat = 3

    private var thumbHeight: CGFloat { trackHeight - 2 * inset }
    private var thumbWidth: CGFloat { press.active ? thumbHeight + 8 : thumbHeight }
    private var travel: CGFloat { trackWidth - 2 * inset - thumbWidth }

    private var thumbOffset: CGFloat {
        min(max((isOn ? travel : 0) + press.dx, 0), travel)
    }

    private var onFraction: Double { travel > 0 ? Double(thumbOffset / travel) : 0 }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.64)
    }

    /// The track colour slides from off to on with the thumb.
    @ViewBuilder private func track(onColor: Color) -> some View {
        if #available(macOS 15, *) {
            Capsule().fill(Palette.trackOff.mix(with: onColor, by: onFraction))
        } else {
            // No Color.mix before macOS 15: fade the on colour in over the off one.
            ZStack {
                Capsule().fill(Palette.trackOff)
                Capsule().fill(onColor).opacity(onFraction)
            }
        }
    }

    var body: some View {
        let onColor = Palette.amber.opacity(dimmed ? 0.5 : 1)
        ZStack(alignment: .leading) {
            track(onColor: onColor)
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
            Capsule()
                .fill(Palette.primary)
                .frame(width: thumbWidth, height: thumbHeight)
                .shadow(color: .black.opacity(0.45), radius: press.active ? 2 : 3, y: press.active ? 0.5 : 1.5)
                .offset(x: inset + thumbOffset)
        }
        .frame(width: trackWidth, height: trackHeight)
        .contentShape(Capsule())
        .animation(motion, value: isOn)
        .animation(motion, value: press.active)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($press) { drag, state, _ in
                    state = Press(active: true, dx: drag.translation.width)
                }
                .onEnded { drag in
                    let dragged = abs(drag.translation.width) > 4
                    let target = dragged ? (isOn ? travel : 0) + drag.translation.width > travel / 2 : !isOn
                    commit(target)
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

    private func commit(_ target: Bool) {
        guard target != isOn else { return }
        if !staticRender {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        onChange(target)
    }
}
