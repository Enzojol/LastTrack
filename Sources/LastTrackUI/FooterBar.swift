import LastTrackCore
import SwiftUI

/// The foot of the menu-bar panel: the idle-sleep and display-held lines while they apply, the
/// power reading (two lines when it must) with a symbol for its source, and the menu, centred
/// against the whole block of lines. Every line takes one size and colour. It draws no background
/// and no horizontal padding: the panel owns both.
struct FooterBar: View {
    let state: PopoverState
    let model: PanelModel
    let actions: PopoverActions

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach([model.idleSleepLine, model.displayHeldLine].compactMap { $0 }, id: \.self) { line in
                    Text(line)
                        .font(.footerLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Two lines at most: the longest readings ("Power adapter · charge unreadable ·
                // temperature critical") can pass the panel's width, and a cut-off reading hides
                // the part that matters.
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: Self.powerSymbol(state.power))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(model.powerLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(L10n.current.powerAccessibility(model.powerLine))
                }
                .font(.footerLine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            menu
        }
    }

    /// The plug on the power adapter, a battery filled to the nearest quarter on battery.
    static func powerSymbol(_ power: PowerReadings) -> String {
        guard power.onBattery else { return "powerplug" }
        guard let percent = power.batteryPercent else { return "battery.50percent" }
        return switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    private var menu: some View {
        Menu {
            Menu(L10n.current.manualHoldMenu) {
                ForEach(ManualHoldSpan.presetHours, id: \.self) { hours in
                    Button(L10n.current.manualHoldForHours(hours)) {
                        actions.startManualHold(.duration(TimeInterval(hours) * 3600))
                    }
                }
                Button(L10n.current.manualHoldUntilTime) { actions.chooseManualHoldTime() }
                Button(L10n.current.manualHoldUntilOff) { actions.startManualHold(.untilTurnedOff) }
            }
            if state.manualHold != nil {
                Button(L10n.current.manualHoldStop) { actions.stopManualHold() }
            }
            Divider()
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
            Button(L10n.current.settingsMenuItem) { actions.openSettings() }
                .keyboardShortcut(",")
            Divider()
            Button(L10n.current.quitMenuItem) { actions.quit() }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.current.menuAccessibility)
    }
}

/// The one quiet line while notifications are off and the offer was not dismissed: what they are
/// for, "Turn On" (opens Settings, where the switch asks macOS) and a cross that dismisses it.
struct NotificationHintLine: View {
    let actions: PopoverActions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L10n.current.notificationHint)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.current.notificationHintAction) { actions.openSettings() }
                .buttonStyle(.link)
                .fixedSize()
            Button { actions.dismissNotificationHint() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L10n.current.notificationHintDismiss)
            .accessibilityLabel(L10n.current.notificationHintDismiss)
        }
        .font(.detailLine)
    }
}
