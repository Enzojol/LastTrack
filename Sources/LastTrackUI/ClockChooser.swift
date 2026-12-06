import LastTrackCore
import SwiftUI

/// The clock time a manual hold runs until, as an alarm clock is set: the time in seven segments
/// on the display, an up and a down key under the hours and under the minutes (minutes move by
/// five), then Cancel and Start. The hold ends at the next time the clock shows that time
/// (`ManualHoldSpan.nextOccurrence`): today if it is still ahead, else tomorrow.
public struct ClockChooserView: View {
    public let onStart: @MainActor @Sendable (ManualHoldSpan) -> Void
    public let onCancel: @MainActor @Sendable () -> Void
    /// Room at the top for the window's buttons when the window's title bar is drawn over.
    public let topInset: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.motionClock) private var clock
    @State private var hour: Int
    @State private var minute: Int

    public static let width: CGFloat = 300
    nonisolated static let minuteStep = 5

    /// Starts on `initial` rounded up to the next five minutes.
    public init(
        initial: Date, calendar: Calendar = .current, topInset: CGFloat = 0, onStart: @escaping @MainActor @Sendable (ManualHoldSpan) -> Void,
        onCancel: @escaping @MainActor @Sendable () -> Void
    ) {
        let start = Self.rounded(initial, calendar: calendar)
        _hour = State(initialValue: start.hour)
        _minute = State(initialValue: start.minute)
        self.onStart = onStart
        self.onCancel = onCancel
        self.topInset = topInset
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
        let finish = Finish(colorScheme)
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.current.manualHoldClockPrompt.uppercased())
                    .font(Typeface.label.font(size: 10.5, weight: 600))
                    .tracking(0.95)
                    .foregroundStyle(Palette.vfdHot)
                    .glow(Palette.vfdGlow, blur: 6)
                    .padding(.top, 3)
                    .padding(.bottom, 2)
                    .padding(.horizontal, 5)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Palette.vfd, lineWidth: 1))
                    .accessibilityAddTraits(.isHeader)
                SegmentTime(
                    text: String(format: "%02d:%02d", hour, minute), height: 46, unitSize: 30, digitGap: 6, unitGap: 6)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(DisplayGlass(finish: finish).equatable())

            HStack(spacing: 0) {
                keys(label: L10n.current.clockHourAccessibility, value: hour) { up in
                    hour = (hour + (up ? 1 : 23)) % 24
                }
                .frame(maxWidth: .infinity)
                keys(label: L10n.current.clockMinuteAccessibility, value: minute) { up in
                    minute = (minute + (up ? Self.minuteStep : 60 - Self.minuteStep)) % 60
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 10) {
                Button(action: { onCancel() }) {
                    keyLabel(L10n.current.cancel)
                }
                .buttonStyle(SmallKeyStyle())
                .keyboardShortcut(.cancelAction)
                Button(action: start) {
                    keyLabel(L10n.current.manualHoldClockConfirm)
                }
                .buttonStyle(SmallKeyStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .padding(.top, topInset)
        .frame(width: Self.width)
        .background(Plate(finish: finish, increasedContrast: contrast == .increased).equatable())
    }

    private func keyLabel(_ text: String) -> some View {
        Text(text)
            .font(Typeface.label.font(size: 14, weight: 600))
            .foregroundStyle(Color(hex: 0x14171A))
            .frame(maxWidth: .infinity, minHeight: 30)
            .contentShape(Rectangle())
    }

    /// An up and a down key; for VoiceOver one adjustable field.
    private func keys(label: String, value: Int, move: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            SmallKey(mark: .down, width: 34, height: 22) { move(false) }
            SmallKey(mark: .up, width: 34, height: 22) { move(true) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%02d", value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(true)
            case .decrement: move(false)
            @unknown default: break
            }
        }
    }

    private func start() {
        let now = clock.frozen ?? Date()
        guard let span = Self.span(hour: hour, minute: minute, after: now) else { return }
        onStart(span)
    }
}
