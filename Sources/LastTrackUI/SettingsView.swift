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

/// The Settings window's content: a grouped form with one section for each of `ConfigSection` and
/// a native control for every setting of `ConfigKey` (a switch, a stepper beside its value, a
/// menu, or a list with a field to add to it), the help under its title in secondary text.
public struct SettingsView: View {
    public let state: SettingsState
    public let actions: SettingsActions
    /// The sections drawn, in order: all of them in the window; a capture shows a few at a time
    /// when the whole form is taller than a screen.
    public let sections: [ConfigSection]

    @Environment(\.staticRender) private var staticRender

    public static let width: CGFloat = Metrics.settingsWidth

    public init(state: SettingsState, actions: SettingsActions, sections: [ConfigSection] = ConfigSection.allCases) {
        self.state = state
        self.actions = actions
        self.sections = sections
    }

    public var body: some View {
        Form {
            ForEach(sections, id: \.self) { section in
                Section(section.headerTitle) {
                    ForEach(section.keys, id: \.self) { key in
                        SettingRow(key: key, state: state, actions: actions)
                    }
                }
            }
        }
        .formStyle(.grouped)
        // A render has no window to scroll in: the form takes the height of its rows.
        .scrollDisabled(staticRender)
        .fixedSize(horizontal: false, vertical: staticRender)
        .frame(width: Self.width)
    }
}

extension ConfigSection {
    /// The section's name as a header. The stored words are upper case, for the command line.
    fileprivate var headerTitle: String {
        let lower = title.lowercased()
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }
}

/// One setting: its title and help, and the native control that sets it.
private struct SettingRow: View {
    let key: ConfigKey
    let state: SettingsState
    let actions: SettingsActions

    private var value: ConfigValue { key.value(in: state.settings) }

    /// The per-event switches and "hide names" wait for the master notification switch.
    private var disabled: Bool {
        key.section == .notifications && key != .notifications && !state.settings.notificationsEnabled
    }

    var body: some View {
        Group {
            switch key.kind {
            case .names, .folders:
                ListEditor(key: key, entries: listEntries, labels: labels, apply: actions.apply)
            case .bool:
                toggle
            case .choice where key == .endAction:
                endActionPicker
            case .choice:
                languagePicker
            case .integer, .seconds:
                NumberRow(key: key, value: value, labels: labels, help: helpLine, apply: actions.apply)
            }
        }
        .disabled(disabled)
    }

    private var listEntries: [String] {
        if case .list(let entries) = value { return entries }
        return []
    }

    private var helpLine: String? {
        guard key == .notifications else { return key.help }
        // Refused: the warning under the title says it, once.
        return state.notificationsRefused ? nil : state.notificationStatusLine
    }

    /// Said when macOS refuses what the master notification switch asks for.
    private var warning: String? {
        key == .notifications && state.notificationsRefused ? L10n.current.notificationsRefusedLine : nil
    }

    /// The row's visible label. The end-action row says "Action": the section header above it
    /// already gives the setting's title.
    private var visibleTitle: String {
        key == .endAction ? L10n.current.endActionRowLabel : key.title
    }

    private var labels: some View {
        SettingLabels(title: visibleTitle, help: helpLine, warning: warning)
    }

    private var toggle: some View {
        Toggle(
            isOn: Binding(
                get: { value == .bool(true) },
                set: { on in
                    if key == .notifications {
                        actions.setNotifications(on)
                    } else if let assignment = try? ConfigAssignment(key, .bool(on)) {
                        actions.apply(assignment)
                    }
                })
        ) {
            labels
        }
        .toggleStyle(.switch)
        .accessibilityLabel(key.title)
        .accessibilityValue(L10n.current.configValueText(key, value))
        // The refusal is the thing to hear when it applies, in place of the help.
        .accessibilityHint(warning ?? helpLine ?? "")
    }

    private var endActionPicker: some View {
        Picker(
            selection: Binding(get: { state.settings.endAction }, set: { actions.apply(.endAction($0)) })
        ) {
            ForEach(EndAction.allCases, id: \.self) { action in
                Text(L10n.current.endActionSelectorLabel(action)).tag(action)
            }
        } label: {
            labels
        }
        .disabled(state.endActionLocked)
        .accessibilityLabel(key.title)
        .accessibilityValue(L10n.current.endActionSelectorLabel(state.settings.endAction))
        .accessibilityHint(state.endActionLocked ? L10n.current.endActionLocked : "")
    }

    private var languagePicker: some View {
        Picker(
            selection: Binding(
                get: { state.settings.language?.rawValue ?? ConfigKey.systemLanguage },
                set: { raw in
                    if let assignment = try? ConfigAssignment(key, .text(raw)) { actions.apply(assignment) }
                })
        ) {
            ForEach([nil] + Language.allCases.map { Optional($0) }, id: \.self) { language in
                Text(L10n.current.languageChoiceName(language))
                    .tag(language?.rawValue ?? ConfigKey.systemLanguage)
            }
        } label: {
            labels
        }
        .accessibilityLabel(key.title)
    }
}

/// A setting's title, the help under it in secondary text, and a warning in orange when macOS
/// refuses what the setting asks for.
private struct SettingLabels: View {
    let title: String
    let help: String?
    var warning: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let help {
                Text(help)
                    .font(.detailLine)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning {
                WarningLine(text: warning)
                    .padding(.top, 2)
            }
        }
    }
}

/// How the stepper beside a number moves it: a step per press, snapped to the step, within the range.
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

/// A number: its value as text with a stepper beside it, which moves it by `ConfigStep`. VoiceOver
/// hears one adjustable element with the title, the value and the help as its hint.
private struct NumberRow<Labels: View>: View {
    let key: ConfigKey
    let value: ConfigValue
    let labels: Labels
    let help: String?
    let apply: @MainActor @Sendable (ConfigAssignment) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var number: Double {
        if case .number(let n) = value { return n }
        return 0
    }

    private var text: String { L10n.current.configValueText(key, value) }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(text)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy, value: text)
                    .accessibilityHidden(true)
                Stepper(key.title, onIncrement: { move(up: true) }, onDecrement: { move(up: false) })
                    .labelsHidden()
                    .accessibilityLabel(key.title)
                    .accessibilityValue(text)
                    .accessibilityHint(help ?? "")
            }
        } label: {
            labels.accessibilityHidden(true)
        }
    }

    private func move(up: Bool) {
        let next = ConfigStep.next(number, key: key, up: up)
        guard next != number, let assignment = try? ConfigAssignment(key, .number(next)) else { return }
        apply(assignment)
    }
}

/// A list setting: its title and help, a row for each entry with a remove button, then a field
/// with "Add". A refused entry is said in orange under the field, in the words
/// `lasttrack config set` uses.
private struct ListEditor<Labels: View>: View {
    let key: ConfigKey
    let entries: [String]
    let labels: Labels
    let apply: @MainActor @Sendable (ConfigAssignment) -> Void

    @State private var draft = ""
    @State private var problem: String?

    private var canAdd: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        labels
        if entries.isEmpty {
            Text(L10n.current.listEmpty)
                .foregroundStyle(.secondary)
        }
        ForEach(entries, id: \.self) { entry in
            HStack(spacing: 8) {
                Text(entry)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: { remove(entry) }) {
                    Image(systemName: "minus.circle.fill")
                        .imageScale(.large)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.current.removeEntry)
                .accessibilityLabel("\(L10n.current.removeEntry) \(entry)")
            }
        }
        HStack(spacing: 8) {
            TextField(key.title, text: $draft, prompt: Text(L10n.current.configEntryPlaceholder(key)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            Button(L10n.current.addEntry, action: add)
                .disabled(!canAdd)
        }
        if let problem {
            WarningLine(text: problem)
        }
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
