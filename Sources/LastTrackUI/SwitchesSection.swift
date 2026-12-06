import LastTrackCore
import SwiftUI

/// The two switch rows of the menu-bar panel, the end-action choice under the first, the
/// Automation consent warning under it and the control-socket problem at the bottom. It draws no
/// background and no horizontal padding: the panel owns both.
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
                WarningLine(text: line)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.switchesRow)
            }
            SwitchRow(
                model: model.lid,
                onChange: { actions.setLidAwake($0) },
                onRequestPermission: { actions.requestPermission() },
                onResetSleep: { actions.resetSleep() },
                onCancelPending: {})
                .padding(.top, Metrics.sectionSpacing)
            if let problem = model.problemLine {
                WarningLine(text: problem)
                    .padding(.top, Metrics.sectionSpacing)
                    .transition(.switchesRow)
            }
        }
        .animation(.snappy, value: model)
    }
}

/// A hairline between two groups of a window's content.
struct StripDivider: View {
    var body: some View {
        Divider().accessibilityHidden(true)
    }
}

private extension AnyTransition {
    /// A line that appears or leaves with a short fade and a small move; Reduce Motion keeps the
    /// fade only.
    static var switchesRow: AnyTransition {
        .modifier(active: SwitchesRowTransition(progress: 0), identity: SwitchesRowTransition(progress: 1))
    }
}

private struct SwitchesRowTransition: ViewModifier {
    let progress: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .offset(y: reduceMotion ? 0 : (1 - progress) * -6)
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
    /// The end-action switch only: its choice, on its own line under the detail.
    var selector: PanelModel.Selector? = nil
    var onSelect: @MainActor (EndAction) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title)
                        .font(.switchTitle)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    primaryLine
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(model.title, isOn: Binding(get: { model.isOn }, set: { onChange($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(model.title)
                    .accessibilityValue(model.detail.text)
            }
            if let selector {
                EndActionSelector(action: selector.action, locked: selector.locked, onChange: onSelect)
            }
            actions
        }
    }

    /// The line under the title: the state mark, then the state in words, or the permission link.
    private var primaryLine: some View {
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
