import LastTrackCore
import SwiftUI

/// What the Settings window draws: every setting of `ConfigKey`, the notification permission, and
/// whether the end action may change now.
public struct SettingsState: Equatable, Sendable {
    public var settings: LastTrackCore.Settings
    public var notificationAuthorization: NotificationAuthorization
    /// A countdown runs: the end-action selector cannot move.
    public var endActionLocked: Bool

    public init(settings: LastTrackCore.Settings, notificationAuthorization: NotificationAuthorization, endActionLocked: Bool = false) {
        self.settings = settings
        self.notificationAuthorization = notificationAuthorization
        self.endActionLocked = endActionLocked
    }

    /// The line under the master notification switch: the help before macOS was asked, then what
    /// macOS says.
    public var notificationStatusLine: String? {
        notificationAuthorization == .notDetermined
            ? ConfigKey.notifications.help
            : L10n.current.notificationAuthorizationStatus(notificationAuthorization)
    }

    /// Said plainly when notifications are on and macOS does not let them through.
    public var notificationsRefused: Bool {
        settings.notificationsEnabled && (notificationAuthorization == .denied || notificationAuthorization == .unavailable)
    }
}

/// Callbacks from the Settings window. It changes nothing by itself.
public struct SettingsActions: Sendable {
    /// One validated setting, sent to the app like `lasttrack config set`.
    public var apply: @MainActor @Sendable (ConfigAssignment) -> Void
    /// The master notification switch. Turning it on is the one moment the app asks macOS for the
    /// permission.
    public var setNotifications: @MainActor @Sendable (Bool) -> Void

    public init(
        apply: @escaping @MainActor @Sendable (ConfigAssignment) -> Void,
        setNotifications: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        self.apply = apply
        self.setNotifications = setNotifications
    }

    public static let noop = SettingsActions(apply: { _ in }, setNotifications: { _ in })
}

/// The Settings window's content, in the panel's own look: the window is the plate, each section a
/// stamped label printed on it over a black control strip, each setting a printed title (and a
/// line of help) beside the part that sets it: the slide switch, the end-action selector, a value
/// in a small smoked window between two aluminium keys, the lamps of the language selector, the
/// lists in a smoked window. Every setting of `ConfigKey`, in its sections.
public struct SettingsView: View {
    public let state: SettingsState
    public let actions: SettingsActions

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.staticRender) private var staticRender

    public static let width: CGFloat = 470
    /// Room for the window's buttons in the transparent title bar.
    public static let titleBand: CGFloat = 30

    public init(state: SettingsState, actions: SettingsActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        let finish = Finish(colorScheme)
        VStack(spacing: 0) {
            Text(L10n.current.settingsWindowTitle.uppercased())
                .font(Typeface.wide.font(size: 11, weight: 400))
                .tracking(1.6)
                .foregroundStyle(finish.ink.opacity(0.8))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.titleBand)
                .accessibilityAddTraits(.isHeader)
            if staticRender {
                sections
            } else {
                ScrollView(.vertical) { sections }
                    .scrollIndicators(.automatic)
            }
        }
        .frame(width: Self.width)
        .background(Plate(finish: finish, increasedContrast: contrast == .increased).equatable())
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(ConfigSection.allCases, id: \.self) { section in
                SettingsSection(section: section, state: state, actions: actions)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }
}

/// A stamped label on the plate, then the section's settings on a black strip.
private struct SettingsSection: View {
    let section: ConfigSection
    let state: SettingsState
    let actions: SettingsActions

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(section.title)
                .font(Typeface.label.font(size: 11, weight: 600))
                .tracking(1.2)
                .foregroundStyle(Finish(colorScheme).ink.opacity(0.85))
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(section.keys.enumerated()), id: \.element) { index, key in
                    if index > 0 { StripDivider() }
                    SettingRow(key: key, state: state, actions: actions)
                        .opacity(dimmed(key) ? 0.55 : 1)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 2)
            .background(StripBackground(finish: .graphite).equatable())
        }
    }

    /// The per-event toggles and "hide names" read as secondary while the master switch is off;
    /// they still work, so a choice can be made before turning notifications on.
    private func dimmed(_ key: ConfigKey) -> Bool {
        key.section == .notifications && key != .notifications && !state.settings.notificationsEnabled
    }
}

/// One setting: its printed title and help, and its control (beside them, or under them for a list).
private struct SettingRow: View {
    let key: ConfigKey
    let state: SettingsState
    let actions: SettingsActions

    private var value: ConfigValue { key.value(in: state.settings) }

    var body: some View {
        switch key.kind {
        case .names, .folders:
            VStack(alignment: .leading, spacing: 8) {
                labels
                ListEditor(key: key, entries: listEntries, apply: actions.apply)
            }
            .padding(.vertical, 11)
        default:
            HStack(alignment: .center, spacing: 12) {
                labels.frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            .padding(.vertical, 11)
        }
    }

    private var listEntries: [String] {
        if case .list(let entries) = value { return entries }
        return []
    }

    private var helpLine: String? {
        guard key == .notifications else { return key.help }
        // Refused: the amber line below says it, once.
        return state.notificationsRefused ? nil : state.notificationStatusLine
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(key.title)
                .font(Typeface.label.font(size: 14, weight: 600))
                .foregroundStyle(Palette.print)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            if let help = helpLine {
                Text(help)
                    .font(Typeface.label.font(size: 12, weight: 400))
                    .foregroundStyle(Palette.print2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if key == .notifications, state.notificationsRefused {
                Text(L10n.current.notificationsRefusedLine)
                    .font(Typeface.label.font(size: 12, weight: 500))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var control: some View {
        switch key.kind {
        case .bool:
            let isOn = value == .bool(true)
            SlideSwitch(
                isOn: isOn, label: key.title, value: L10n.current.configValueText(key, value),
                onChange: { on in
                    if key == .notifications {
                        actions.setNotifications(on)
                    } else if let assignment = try? ConfigAssignment(key, .bool(on)) {
                        actions.apply(assignment)
                    }
                })
        case .choice where key == .endAction:
            EndActionSelector(
                action: state.settings.endAction, locked: state.endActionLocked,
                onChange: { actions.apply(.endAction($0)) })
        case .choice:
            SourceSelector(
                choices: ([nil] + Language.allCases.map { Optional($0) }).map {
                    (value: $0?.rawValue ?? ConfigKey.systemLanguage, label: L10n.current.languageChoiceName($0))
                },
                selected: state.settings.language?.rawValue ?? ConfigKey.systemLanguage,
                accessibilityLabel: key.title,
                onChange: { raw in
                    if let assignment = try? ConfigAssignment(key, .text(raw)) { actions.apply(assignment) }
                })
        case .integer, .seconds:
            NumberControl(key: key, value: value, apply: actions.apply)
        case .names, .folders:
            EmptyView()
        }
    }
}

/// How the keys beside a number move it: a step per press, snapped to the step, within the range.
enum ConfigStep {
    static func step(for key: ConfigKey) -> Double {
        switch key {
        case .grace: 30
        case .waitingPatience: 60
        case .batteryFloor: 5
        default: 1
        }
    }

    /// The next value up or down from `value`: the next multiple of the step, clamped to the range.
    static func next(_ value: Double, key: ConfigKey, up: Bool) -> Double {
        let step = step(for: key)
        let (low, high): (Double, Double) = switch key.kind {
        case .integer(let range): (Double(range.lowerBound), Double(range.upperBound))
        case .seconds(let range): (range.lowerBound, range.upperBound)
        default: (value, value)
        }
        let moved = up ? ((value / step).rounded(.down) + 1) * step : ((value / step).rounded(.up) - 1) * step
        return min(max(moved, low), high)
    }
}

/// A number: its value in a small smoked window between a minus and a plus key. VoiceOver hears one
/// adjustable element.
private struct NumberControl: View {
    let key: ConfigKey
    let value: ConfigValue
    let apply: @MainActor @Sendable (ConfigAssignment) -> Void

    private var number: Double {
        if case .number(let n) = value { return n }
        return 0
    }

    var body: some View {
        HStack(spacing: 6) {
            SmallKey(mark: .minus) { move(up: false) }
                .accessibilityHidden(true)
            Readout(text: L10n.current.configValueText(key, value), width: 104)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(key.title)
                .accessibilityValue(L10n.current.configValueText(key, value))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(up: true)
                    case .decrement: move(up: false)
                    @unknown default: break
                    }
                }
            SmallKey(mark: .plus) { move(up: true) }
                .accessibilityHidden(true)
        }
        .fixedSize()
    }

    private func move(up: Bool) {
        let next = ConfigStep.next(number, key: key, up: up)
        guard next != number, let assignment = try? ConfigAssignment(key, .number(next)) else { return }
        apply(assignment)
    }
}

/// A list setting: its entries in a smoked window, each with "Remove", and a field with "Add".
/// A refused entry is said in amber under the field, in the words `lasttrack config set` uses.
private struct ListEditor: View {
    let key: ConfigKey
    let entries: [String]
    let apply: @MainActor @Sendable (ConfigAssignment) -> Void

    @Environment(\.staticRender) private var staticRender
    @State private var draft = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 5) {
                if entries.isEmpty {
                    DisplayText(text: L10n.current.listEmpty, size: 12.5, weight: 600, color: Palette.vfdDim, blur: 4)
                }
                ForEach(entries, id: \.self) { entry in
                    HStack(spacing: 8) {
                        DisplayText(text: entry, size: 12.5, weight: 700, blur: 4)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(action: { remove(entry) }) {
                            Text(L10n.current.removeEntry).underline()
                                .font(Typeface.label.font(size: 11, weight: 500))
                                .foregroundStyle(Palette.vfdDim)
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(L10n.current.removeEntry) \(entry)")
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DisplayGlass(finish: .graphite, radius: 6).equatable())

            HStack(spacing: 8) {
                field
                Button(action: add) {
                    Text(L10n.current.addEntry)
                        .font(Typeface.label.font(size: 12, weight: 600))
                        .foregroundStyle(Color(hex: 0x14171A))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 22)
                        .fixedSize()
                }
                .buttonStyle(SmallKeyStyle())
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty && !staticRender)
            }
            if let problem {
                Text(problem)
                    .font(Typeface.label.font(size: 12, weight: 500))
                    .foregroundStyle(Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Group {
            if staticRender {
                // ImageRenderer cannot draw a text field: its empty face.
                Text(L10n.current.configEntryPlaceholder(key))
                    .foregroundStyle(Palette.printOff)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(L10n.current.configEntryPlaceholder(key), text: $draft)
                    .textFieldStyle(.plain)
                    .foregroundStyle(Palette.print)
                    .onSubmit(add)
            }
        }
        .font(Typeface.label.font(size: 12.5, weight: 500))
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(shape.fill(Color.black.opacity(0.55)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .accessibilityLabel(key.title)
    }

    private func add() {
        let entry = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { return }
        do {
            apply(try ConfigAssignment(key, .list(entries + [entry])))
            draft = ""
            problem = nil
        } catch let error as ConfigError {
            problem = error.message
        } catch {
            problem = nil
        }
    }

    private func remove(_ entry: String) {
        guard let assignment = try? ConfigAssignment(key, .list(entries.filter { $0 != entry })) else { return }
        problem = nil
        apply(assignment)
    }
}
