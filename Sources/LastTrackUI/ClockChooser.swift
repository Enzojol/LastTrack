import LastTrackCore
import SwiftUI

/// The clock time a manual hold runs until: a native hour-and-minute field (typed, or moved with
/// the arrow keys), then Cancel and Start.
/// The hold ends at the next time the clock shows that time (`ManualHoldSpan.nextOccurrence`):
/// today if it is still ahead, else tomorrow.
public struct ClockChooserView: View {
    public let onStart: @MainActor @Sendable (ManualHoldSpan) -> Void
    public let onCancel: @MainActor @Sendable () -> Void

    @Environment(\.motionClock) private var clock
    @State private var time: Date
    private let calendar: Calendar

    public static let width: CGFloat = 300
    nonisolated static let minuteStep = 5

    /// Starts on `initial` rounded up to the next five minutes.
    public init(
        initial: Date, calendar: Calendar = .current, onStart: @escaping @MainActor @Sendable (ManualHoldSpan) -> Void,
        onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        let start = Self.rounded(initial, calendar: calendar)
        let day = calendar.startOfDay(for: initial)
        _time = State(initialValue: calendar.date(bySettingHour: start.hour, minute: start.minute, second: 0, of: day) ?? initial)
        self.calendar = calendar
        self.onStart = onStart
        self.onCancel = onCancel
    }

    /// `date`'s hour and minute, the minute rounded up to the next multiple of five.
    nonisolated static func rounded(_ date: Date, calendar: Calendar) -> (hour: Int, minute: Int) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let total = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let up = ((total + minuteStep - 1) / minuteStep) * minuteStep % (24 * 60)
        return (up / 60, up % 60)
    }

    /// The span for `hour:minute` after `now`; nil for an impossible time (never from the keys).
    nonisolated static func span(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> ManualHoldSpan? {
        ManualHoldSpan.nextOccurrence(hour: hour, minute: minute, after: now, calendar: calendar).map { .until($0) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.current.manualHoldClockPrompt)
                .font(.panelHeadline)
                .accessibilityAddTraits(.isHeader)
            DatePicker(L10n.current.manualHoldClockPrompt, selection: $time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.field)
                .labelsHidden()
                .accessibilityLabel(L10n.current.manualHoldClockPrompt)
                .environment(\.calendar, calendar)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(L10n.current.cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.current.manualHoldClockConfirm, action: start)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }

    private func start() {
        let now = clock.frozen ?? Date()
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        guard let span = Self.span(hour: parts.hour ?? 0, minute: parts.minute ?? 0, after: now, calendar: calendar) else { return }
        onStart(span)
    }
}
