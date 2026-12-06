import LastTrackCore
import SwiftUI

/// The end-action choice, Shut Down or Sleep, as a small segmented picker. It never keeps its own
/// value: the caller owns the truth. Locked (a countdown runs), it is disabled and says why to
/// VoiceOver.
struct EndActionSelector: View {
    let action: EndAction
    let locked: Bool
    let onChange: @MainActor (EndAction) -> Void

    var body: some View {
        Picker(
            L10n.current.endActionSelectorAccessibility,
            selection: Binding(get: { action }, set: { if !locked, $0 != action { onChange($0) } })
        ) {
            ForEach([EndAction.shutdown, .sleep], id: \.self) { value in
                Text(L10n.current.endActionSelectorLabel(value)).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .disabled(locked)
        .accessibilityLabel(L10n.current.endActionSelectorAccessibility)
        .accessibilityValue(L10n.current.endActionName(action))
        .accessibilityHint(locked ? L10n.current.endActionLocked : "")
    }
}
