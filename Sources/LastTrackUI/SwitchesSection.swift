import LastTrackCore
import SwiftUI

/// The two switch rows of the menu-bar panel, the end-action choice under the first, the
/// Automation consent warning under it, a failed install of the permission and a rule left by an
/// earlier version under the second, and the control-socket problem at the bottom. It draws no background and no horizontal padding: the
/// panel owns both.
struct SwitchesSection: View {
    let state: PopoverState
    let model: PanelModel
    let actions: PopoverActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.switchesSection, dryRun: state.dryRun))
            SwitchRow(
                model: model.shutdown,
                onChange: { actions.setShutdownArmed($0) },
                onRequestPermission: {},
                onResetSleep: {},
                onCancelPending: { actions.cancelCountdown() })
            // The choice spans the row and sits as far from the row above as from the one below.
            EndActionSelector(
                action: model.selector.action, locked: model.selector.locked, onChange: { actions.setEndAction($0) })
                .padding(.top, Metrics.sectionSpacing)
            if let line = model.consentLine {
                WarningLine(text: line)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
            SwitchRow(
                model: model.lid,
                onChange: { actions.setLidAwake($0) },
                onRequestPermission: { actions.requestPermission() },
                onResetSleep: { actions.resetSleep() },
                onCancelPending: {})
                .padding(.top, Metrics.sectionSpacing)
            if let line = model.privilegeLine {
                WarningLine(text: line, detail: model.privilegeDetail)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
            if let line = model.olderRuleLine {
                VStack(alignment: .leading, spacing: 6) {
                    WarningLine(text: line)
                    Button(StuckAwake.reinstallAction) { actions.requestPermission() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityHint(L10n.current.permissionPromptHelp)
                }
                .padding(.top, Metrics.sectionSpacing)
                .transition(.rowFade(reduceMotion: reduceMotion))
            }
            if let problem = model.problemLine {
                WarningLine(text: problem)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
            if let line = model.loginItemLine {
                WarningLine(text: line)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: model)
    }
}

/// The small state mark before a switch's line: a filled dot while the switch does its job
/// (orange on a caution row, green otherwise), a hollow circle while it is on and holds nothing.
/// The line beside it says the same in words.
private struct StateMark: View {
    let indicator: PanelModel.Indicator
    let caution: Bool

    var body: some View {
        Group {
            switch indicator {
            case .active:
                Circle().fill(caution ? Tone.caution : Tone.working)
            case .standby:
                Circle().strokeBorder(.secondary, lineWidth: 1.25)
            case .off:
                Color.clear
            }
        }
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    }
}

private struct SwitchRow: View {
    let model: PanelModel.SwitchModel
    let onChange: @MainActor (Bool) -> Void
    let onRequestPermission: @MainActor () -> Void
    let onResetSleep: @MainActor () -> Void
    let onCancelPending: @MainActor () -> Void

    /// The gap between a row's lines, and before its buttons.
    private static let lineGap: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Self.lineGap) {
            // Line one: the title, and the switch centred on it.
            HStack(alignment: .center, spacing: 12) {
                Text(model.title)
                    .font(.switchTitle)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Toggle(model.title, isOn: Binding(get: { model.isOn }, set: { onChange($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(model.title)
                    .accessibilityValue(model.detail.text)
            }
            // Line two: the state, across the row's full width.
            stateLine
            actions
        }
    }

    /// The line under the title: the state mark, then the state in words, or the permission link.
    private var stateLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if model.indicator != .off {
                StateMark(indicator: model.indicator, caution: model.caution)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                    .transition(.opacity)
            }
            switch model.detail {
            case .plain(let text):
                stateText(text, caution: false)
            case .alert(let text), .stuck(let text), .pending(let text):
                stateText(text, caution: true)
            case .permissionLink(let text):
                Button(text) { onRequestPermission() }
                    .buttonStyle(.inlineAction(caution: true, chevron: true))
                    .font(.detailLine.weight(.medium))
                    .help(L10n.current.permissionPromptHelp)
                    .accessibilityLabel(L10n.current.permissionNeededAccessibility)
                    .accessibilityHint(L10n.current.permissionPromptHelp)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stateText(_ text: String, caution: Bool) -> some View {
        Text(text)
            .font(caution ? Font.detailLine.weight(.medium) : .detailLine)
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(caution ? AnyShapeStyle(Tone.caution) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    /// The buttons a stuck or pending state offers, under the line.
    @ViewBuilder private var actions: some View {
        switch model.detail {
        case .stuck:
            // Wraps the second button to its own line when both do not fit (French).
            FlowLayout(spacing: 8, lineSpacing: 6) {
                Button(StuckAwake.resetAction) { onResetSleep() }
                    .help(L10n.current.resetSleepHelp)
                    .accessibilityHint(L10n.current.resetSleepHelp)
                Button(StuckAwake.reinstallAction) { onRequestPermission() }
                    .accessibilityHint(L10n.current.permissionPromptHelp)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .pending:
            Button(L10n.current.cancel) { onCancelPending() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(L10n.current.cancelSleepAccessibility)
        case .plain, .alert, .permissionLink:
            EmptyView()
        }
    }
}
