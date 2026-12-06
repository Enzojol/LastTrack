import AppKit
import LastTrackCore
import SwiftUI

/// The end-action choice, Shut Down or Sleep, as a small segmented control across the full width it
/// is given. It never keeps its own value: the caller owns the truth. Locked (a countdown runs), it
/// is disabled and says why to VoiceOver.
struct EndActionSelector: View {
    let action: EndAction
    let locked: Bool
    let onChange: @MainActor (EndAction) -> Void

    private static let choices: [EndAction] = [.shutdown, .sleep]

    var body: some View {
        SegmentedChoice(
            labels: Self.choices.map { L10n.current.endActionSelectorLabel($0) },
            selected: Self.choices.firstIndex(of: action) ?? 0,
            accessibilityLabel: L10n.current.endActionSelectorAccessibility,
            accessibilityHint: locked ? L10n.current.endActionLocked : "",
            onSelect: { index in
                if !locked, Self.choices[index] != action { onChange(Self.choices[index]) }
            }
        )
        .controlSize(.small)
        .disabled(locked)
        .accessibilityLabel(L10n.current.endActionSelectorAccessibility)
        .accessibilityValue(L10n.current.endActionName(action))
        .accessibilityHint(locked ? L10n.current.endActionLocked : "")
    }
}

/// The system's segmented control, small, with equal segments that share whatever width the layout
/// offers. SwiftUI's own segmented picker stays at the width of its words on macOS.
private struct SegmentedChoice: NSViewRepresentable {
    let labels: [String]
    let selected: Int
    let accessibilityLabel: String
    let accessibilityHint: String
    let onSelect: @MainActor (Int) -> Void

    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: labels, trackingMode: .selectOne, target: context.coordinator,
            action: #selector(Coordinator.selectionChanged(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        for (index, label) in labels.enumerated() where control.label(forSegment: index) != label {
            control.setLabel(label, forSegment: index)
        }
        control.selectedSegment = selected
        control.isEnabled = isEnabled
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityHelp(accessibilityHint.isEmpty ? nil : accessibilityHint)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
        let ideal = control.fittingSize
        return CGSize(width: proposal.width ?? ideal.width, height: ideal.height)
    }

    @MainActor final class Coordinator: NSObject {
        var onSelect: @MainActor (Int) -> Void

        init(onSelect: @escaping @MainActor (Int) -> Void) { self.onSelect = onSelect }

        @objc func selectionChanged(_ control: NSSegmentedControl) {
            onSelect(control.selectedSegment)
        }
    }
}
