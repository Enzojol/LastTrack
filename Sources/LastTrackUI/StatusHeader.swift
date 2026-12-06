import LastTrackCore
import SwiftUI

/// The status line: a lamp that is lit while somebody works, and the headline.
struct StatusHeader: View {
    let state: PopoverState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    private var lit: Bool { state.agentCount > 0 }

    var body: some View {
        HStack(spacing: 10) {
            lamp
            numericText(state.headline, size: 17, weight: .semibold)
                .foregroundStyle(lit ? Palette.primary : Palette.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var lamp: some View {
        ZStack {
            if lit {
                Circle().fill(Palette.amber)
                Circle().fill(Palette.amber)
                    .blur(radius: 5)
                    .opacity(glow ? 0.75 : 0.35)
            } else {
                Circle().strokeBorder(Palette.tertiary, lineWidth: 1.5)
            }
        }
        .frame(width: 8, height: 8)
        .frame(width: 12, height: 12)
        .onAppear {
            guard lit, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { glow = true }
        }
        .accessibilityHidden(true)
    }
}
