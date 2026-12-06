import LastTrackCore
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
                // Two lines at most: the longest readings ("Power adapter · charge unreadable ·
                // temperature critical") do not fit in 320 pt, and a cut-off reading hides the
                // part that matters.
                numericText(state.power.summary, size: 11)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(L10n.current.powerAccessibility(state.power.summary))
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
                    L10n.current.keepAwakeMenuItem,
                    isOn: Binding(
                        get: { state.keepAwakeWhileWorking },
                        set: { actions.setKeepAwakeWhileWorking($0) }))
                Toggle(
                    L10n.current.launchAtLoginMenuItem,
                    isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { actions.setLaunchAtLogin($0) }))
                Divider()
                Button(L10n.current.quitMenuItem) { actions.quit() }
            } label: {
                glyph
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.current.menuAccessibility)
        }
    }
}
