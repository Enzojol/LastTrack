import LastTrackCore
import SwiftUI

/// The foot of the plate: the idle-sleep line while agents work, battery and thermal in one line
/// (two when it must), and the round menu button with the native menu behind it.
struct FooterBar: View {
    let state: PopoverState
    let model: PanelModel
    let actions: PopoverActions

    @Environment(\.staticRender) private var staticRender
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink = Finish(colorScheme).ink
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if let line = model.idleSleepLine {
                    Text(line)
                        .font(Typeface.label.font(size: 12, weight: 500))
                        .foregroundStyle(ink.opacity(0.78))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Two lines at most: the longest readings ("Power adapter · charge unreadable ·
                // temperature critical") can pass 320 pt, and a cut-off reading hides the part
                // that matters.
                Text(model.powerLine)
                    .font(Typeface.label.font(size: 12.5, weight: 500))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(L10n.current.powerAccessibility(model.powerLine))
            }
            Spacer(minLength: 0)
            menu
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .padding(.top, 9)
        .padding(.bottom, 2)
    }

    @ViewBuilder private var menu: some View {
        if staticRender {
            MenuKnob()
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
                MenuKnob()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.current.menuAccessibility)
        }
    }
}

/// The round aluminium button with three dots.
struct MenuKnob: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    stops: [.init(color: .white, location: 0), .init(color: Color(hex: 0xCBCFD4), location: 0.58),
                            .init(color: Color(hex: 0x969CA2), location: 1)],
                    center: UnitPoint(x: 0.35, y: 0.28), startRadius: 0, endRadius: 18))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Color(hex: 0x23272B)).frame(width: 3, height: 3)
                }
            }
        }
        .frame(width: 26, height: 26)
        .contentShape(Circle())
    }
}
