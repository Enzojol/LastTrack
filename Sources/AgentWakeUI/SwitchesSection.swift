import AgentWakeCore
import SwiftUI

/// The two switches, each with a one-line state under its title.
struct SwitchesSection: View {
    let state: PopoverState
    let actions: PopoverActions

    var body: some View {
        VStack(spacing: 0) {
            SwitchRow(
                title: Wording.shutdownSwitchTitle,
                detail: state.pendingShutdownDetail ?? state.shutdown.detail,
                isOn: state.shutdown.switchIsOn,
                dimmed: false,
                emphasis: state.pendingShutdownDetail == nil ? shutdownEmphasis : .lit,
                needsPermission: false,
                stuck: false,
                pendingCancel: pendingCancel,
                onChange: { actions.setShutdownArmed($0) },
                onRequestPermission: {},
                onResetSleep: {})
            if let line = state.automationConsentLine {
                Text(line)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 9)
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            SwitchRow(
                title: Wording.lidAwakeSwitchTitle,
                detail: state.lidAwakeDetail,
                isOn: state.lidAwake.switchIsOn,
                dimmed: state.lidAwake.switchIsOn && state.lidAwake != .holding,
                emphasis: lidEmphasis,
                needsPermission: state.lidAwake == .needsPermission,
                stuck: state.sleepDisabledStuck,
                pendingCancel: nil,
                onChange: { actions.setLidAwake($0) },
                onRequestPermission: { actions.requestPermission() },
                onResetSleep: { actions.resetSleep() })
        }
    }

    private var pendingCancel: (@MainActor () -> Void)? {
        guard state.pendingShutdownDetail != nil else { return nil }
        let cancel = actions.cancelCountdown
        return { cancel() }
    }

    private var shutdownEmphasis: SwitchRow.Emphasis {
        switch state.shutdown {
        case .disarmed: .quiet
        case .waitingForAgent, .armed, .countdown: .lit
        }
    }

    private var lidEmphasis: SwitchRow.Emphasis {
        switch state.lidAwake {
        case .off: .quiet
        case .holding: .lit
        case .ready, .releasedBattery, .releasedThermal: .muted
        case .needsPermission: .lit
        }
    }
}

private struct SwitchRow: View {
    enum Emphasis { case quiet, muted, lit }

    let title: String
    let detail: String
    let isOn: Bool
    let dimmed: Bool
    let emphasis: Emphasis
    let needsPermission: Bool
    /// SleepDisabled stuck at 1: the detail is the warning, with the reset and reinstall buttons.
    let stuck: Bool
    /// Shown as "· Annuler" after the detail when set.
    let pendingCancel: (@MainActor () -> Void)?
    let onChange: @MainActor (Bool) -> Void
    let onRequestPermission: @MainActor () -> Void
    let onResetSleep: @MainActor () -> Void

    private var detailColor: Color {
        switch emphasis {
        case .quiet: Palette.tertiary
        case .muted: Palette.secondary
        case .lit: Palette.amber
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                detailLine
            }
            Spacer(minLength: 0)
            SlideSwitch(isOn: isOn, dimmed: dimmed, label: title, value: detail, onChange: onChange)
        }
        .padding(.vertical, 11)
    }

    @ViewBuilder private var detailLine: some View {
        if stuck {
            VStack(alignment: .leading, spacing: 4) {
                Text(detail)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(action: { onResetSleep() }) {
                        HStack(spacing: 3) {
                            Text(StuckAwake.resetAction).underline()
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                    }
                    .buttonStyle(.plain)
                    .help("Ouvre la demande administrateur qui remet SleepDisabled à 0")
                    .accessibilityHint("Ouvre la demande administrateur qui remet SleepDisabled à 0")
                    Button(action: { onRequestPermission() }) {
                        Text(StuckAwake.reinstallAction).underline()
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Ouvre la demande d'autorisation administrateur")
                }
            }
        } else if needsPermission {
            Button(action: { onRequestPermission() }) {
                HStack(spacing: 3) {
                    Text(detail).underline()
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.amber)
            }
            .buttonStyle(.plain)
            .help("Ouvre la demande d'autorisation administrateur")
            .accessibilityLabel("Autorisation requise")
            .accessibilityHint("Ouvre la demande d'autorisation administrateur")
        } else if let pendingCancel {
            HStack(spacing: 4) {
                numericText(detail, size: 11.5, weight: .medium)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: { pendingCancel() }) {
                    Text("· \(Wording.cancel)").underline()
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Annuler la mise en veille")
            }
        } else {
            numericText(detail, size: 11.5, weight: emphasis == .lit ? .medium : .regular)
                .foregroundStyle(detailColor)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }
}
