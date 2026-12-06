import LastTrackCore
import SwiftUI

/// The black control strip under the display: the two slide switches, each with its pilot lamp,
/// title and the line that says its state; the Automation consent warning under the shutdown
/// switch; the control-socket problem at the bottom.
struct SwitchesSection: View {
    let state: PopoverState
    let model: PanelModel
    let actions: PopoverActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.switchesSection, dryRun: state.dryRun))
            SwitchRow(
                model: model.shutdown,
                onChange: { actions.setShutdownArmed($0) },
                onRequestPermission: {},
                onResetSleep: {},
                onCancelPending: { actions.cancelCountdown() },
                selector: model.selector,
                onSelect: { actions.setEndAction($0) })
            if let line = model.consentLine {
                StripNote(text: line)
                    .padding(.bottom, 10)
            }
            StripDivider()
            SwitchRow(
                model: model.lid,
                onChange: { actions.setLidAwake($0) },
                onRequestPermission: { actions.requestPermission() },
                onResetSleep: { actions.resetSleep() },
                onCancelPending: {})
            if let problem = model.problemLine {
                StripDivider()
                StripNote(text: problem, indent: 0)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 2)
        .background(StripBackground(finish: .graphite).equatable())
    }
}

/// The hairline between two rows of the strip: light line under a dark one, as a groove.
struct StripDivider: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1)
            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)
        }
        .accessibilityHidden(true)
    }
}

/// An amber warning printed on the strip, aligned with the switch titles.
struct StripNote: View {
    let text: String
    var indent: CGFloat = 19

    var body: some View {
        Text(text)
            .font(Typeface.label.font(size: 12, weight: 500))
            .foregroundStyle(Palette.amber)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, indent)
    }
}

/// Invisible, for VoiceOver: the section headers of the earlier layout ("at work", "waiting",
/// "switches"), kept so the spoken structure does not change.
struct AccessibilityHeader: View {
    let label: String

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(height: 0.5)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SwitchRow: View {
    let model: PanelModel.SwitchModel
    let onChange: @MainActor (Bool) -> Void
    let onRequestPermission: @MainActor () -> Void
    let onResetSleep: @MainActor () -> Void
    let onCancelPending: @MainActor () -> Void
    /// The end-action switch only: its selector, under the line.
    var selector: PanelModel.Selector? = nil
    var onSelect: @MainActor (EndAction) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            PilotLamp(level: model.lamp.level, amber: model.amberLamp)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title)
                    .font(Typeface.label.font(size: 14, weight: 600))
                    .foregroundStyle(Palette.print)
                    .allowsTightening(true)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                detailLine
                if let selector {
                    EndActionSelector(action: selector.action, locked: selector.locked, onChange: onSelect)
                        .padding(.top, 5)
                }
            }
            // No Spacer: it would add a third 11 pt gap and push the board's one-line titles to two.
            .frame(maxWidth: .infinity, alignment: .leading)
            SlideSwitch(isOn: model.isOn, label: model.title, value: model.detail.text, onChange: onChange)
        }
        .padding(.top, 12)
        .padding(.bottom, 11)
    }

    private var detailFont: Font { Typeface.label.font(size: 12, weight: 400) }

    @ViewBuilder private var detailLine: some View {
        switch model.detail {
        case .plain(let text):
            Text(text)
                .font(detailFont)
                .foregroundStyle(Palette.print2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        case .alert(let text):
            Text(text)
                .font(Typeface.label.font(size: 12, weight: 500))
                .foregroundStyle(Palette.amber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        case .permissionLink(let text):
            Button(action: { onRequestPermission() }) {
                HStack(spacing: 3) {
                    Text(text).underline()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .font(Typeface.label.font(size: 12, weight: 500))
                .foregroundStyle(Palette.amber)
            }
            .buttonStyle(.plain)
            .help(L10n.current.permissionPromptHelp)
            .accessibilityLabel(L10n.current.permissionNeededAccessibility)
            .accessibilityHint(L10n.current.permissionPromptHelp)
        case .stuck(let text):
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(Typeface.label.font(size: 12, weight: 500))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
                // Wraps the second action to its own line when both do not fit (French).
                FlowLayout(spacing: 8, lineSpacing: 3) {
                    Button(action: { onResetSleep() }) {
                        HStack(spacing: 3) {
                            Text(StuckAwake.resetAction).underline()
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .font(Typeface.label.font(size: 12, weight: 600))
                        .foregroundStyle(Palette.amber)
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help(L10n.current.resetSleepHelp)
                    .accessibilityHint(L10n.current.resetSleepHelp)
                    Button(action: { onRequestPermission() }) {
                        Text(StuckAwake.reinstallAction).underline()
                            .font(detailFont)
                            .foregroundStyle(Palette.print2)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L10n.current.permissionPromptHelp)
                }
            }
        case .pending(let text):
            // "Cancel" under the line rather than in the middle of a wrapped sentence.
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(Typeface.label.font(size: 12, weight: 500))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: { onCancelPending() }) {
                    Text(L10n.current.cancel).underline()
                        .font(Typeface.label.font(size: 12, weight: 600))
                        .foregroundStyle(Palette.amber)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.current.cancelSleepAccessibility)
            }
        }
    }
}
