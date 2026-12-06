import AgentWakeCore
import SwiftUI

/// Battery and thermal in one line, and the small menu. Above them, while agents work, the line
/// saying idle sleep is prevented.
struct FooterBar: View {
    let state: PopoverState
    let actions: PopoverActions
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let line = state.idleSleepLine {
                Text(line)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                numericText(state.power.frenchSummary, size: 11)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .accessibilityLabel("Alimentation : \(state.power.frenchSummary)")
                Spacer(minLength: 0)
                menu
            }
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
                    Wording.keepAwakeWhileWorking,
                    isOn: Binding(
                        get: { state.keepAwakeWhileWorking },
                        set: { actions.setKeepAwakeWhileWorking($0) }))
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
