import AgentWakeCore
import SwiftUI

/// Battery and thermal in one line, and the small menu.
struct FooterBar: View {
    let state: PopoverState
    let actions: PopoverActions
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        HStack(spacing: 8) {
            numericText(state.power.frenchSummary, size: 11)
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .accessibilityLabel("Alimentation : \(state.power.frenchSummary)")
            Spacer(minLength: 0)
            menu
        }
    }

    private var glyph: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Palette.secondary)
            .frame(width: 26, height: 20)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var menu: some View {
        if staticRender {
            glyph
        } else {
            Menu {
                Toggle(
                    Wording.launchAtLogin,
                    isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { actions.setLaunchAtLogin($0) }))
                Divider()
                Button(Wording.quit) { actions.quit() }
            } label: {
                glyph
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Menu AgentWake")
        }
    }
}
