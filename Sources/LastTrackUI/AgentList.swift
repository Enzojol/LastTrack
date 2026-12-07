import LastTrackCore
import SwiftUI

/// The middle of the panel: the sessions, or a calm empty state while nobody is listed, then the
/// line about sessions whose state cannot be told. The times tick once a second, and only while
/// the panel is on screen and someone is listed (`MotionSchedule.popoverInterval`).
struct AgentSection: View {
    let state: PopoverState
    let model: PanelModel
    /// The panel is on screen: the times may tick.
    let visible: Bool
    var onShowApp: @MainActor @Sendable (Int32) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.showsAgents {
                ClockReader(interval: MotionSchedule.popoverInterval(state, visible: visible, reduceMotion: reduceMotion)) { now in
                    AgentList(state: state, now: now, onShowApp: onShowApp)
                }
            } else if let standby = model.standby {
                EmptyState(standby: standby)
            }
            if let uncertain = model.uncertainLine {
                UncertainLine(text: uncertain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sessions at work, each with its notes, subagents and "+ N more" under it, then the sessions
/// waiting for you. As tall as its rows, up to `maxHeight` and whatever height it is offered, so a
/// window that sizes itself from the smallest height of its content cannot squeeze the list; past
/// `maxHeight` it scrolls.
struct AgentList: View {
    let state: PopoverState
    let now: Date
    var onShowApp: @MainActor @Sendable (Int32) -> Void = { _ in }
    static let maxHeight = Metrics.listMaxHeight

    /// How far a hovered row's fill reaches past the text on each side, and above and below.
    static let rowInset: CGFloat = 8
    static let rowPadding: CGFloat = 6

    @Environment(\.staticRender) private var staticRender
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rowIDs: [String] {
        state.sessions.flatMap { [$0.id] + $0.children.map(\.id) } + state.waiting.map(\.id)
    }

    var body: some View {
        Group {
            if staticRender {
                // No scrolling in a still image: the top of the list, clipped.
                content
                    .frame(maxHeight: Self.maxHeight, alignment: .top)
                    .clipped()
            } else {
                CappedHeight(cap: Self.maxHeight) {
                    ViewThatFits(in: .vertical) {
                        content
                        ScrollView(.vertical) { content }
                    }
                }
            }
        }
        // The fills of hovered rows reach a little past the text, which stays aligned with the
        // rest of the panel and keeps the panel's spacing above and below.
        .padding(.horizontal, -Self.rowInset)
        .padding(.vertical, -Self.rowPadding)
        .animation(reduceMotion ? nil : .snappy, value: rowIDs)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !state.sessions.isEmpty {
                AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.agentsSection, dryRun: false))
            }
            ForEach(state.sessions) { session in
                SessionBlock(
                    row: session, now: now, marks: RowMarks(session: session, in: state),
                    transition: .rowFade(reduceMotion: reduceMotion), onShowApp: onShowApp)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
            if !state.waiting.isEmpty {
                AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.waitingSection, dryRun: false))
            }
            ForEach(state.waiting) { row in
                WaitingBlock(row: row, now: now, marks: RowMarks(waiting: row, in: state), onShowApp: onShowApp)
                    .transition(.rowFade(reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sizes its one subview to its own natural height, at most `cap`, whatever height it is offered.
///
/// A `ViewThatFits` that falls back to a `ScrollView` answers a small offered height with a small
/// view, because a scroll view can be any height. A window sized from its content's smallest
/// height then squeezes the list to a sliver while every other section keeps its size. Asked for
/// its natural height instead, the list answers with its rows' height, and it is placed in the
/// height it got so that the plain rows show when they fit and the scroll view when they do not.
struct CappedHeight: Layout {
    let cap: CGFloat

    /// Rows a fraction of a point taller than their bounds (pixel rounding) still count as fitting,
    /// so that a list exactly as tall as it is allowed to be never turns into a scroll view.
    static let tolerance: CGFloat = 0.5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let natural = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: min(natural.height, cap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let natural = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        // Rows that fit are offered their own height, so the plain rows show; rows that do not are
        // offered exactly the bounds, so the scroll view fills them and draws nothing past them.
        let height = natural.height <= bounds.height + Self.tolerance ? natural.height : bounds.height
        subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

/// The columns of a session's first line: the status mark, the name, the time.
private struct RowLayout<Mark: View, Name: View, Time: View>: View {
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let name: () -> Name
    @ViewBuilder let time: () -> Time

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark().frame(width: StatusMark.width)
            name().frame(maxWidth: .infinity, alignment: .leading)
            time()
        }
        .padding(.vertical, AgentList.rowPadding)
        .frame(minHeight: Metrics.rowHeight)
        // A minimum-height frame is flexible: keep a two-line row from being squeezed into one.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The small mark before a session's name: a green dot while it works, an orange pause sign while
/// it waits for you, so the shape tells them apart as well as the colour.
private struct StatusMark: View {
    let waiting: Bool

    static let width: CGFloat = 12
    static let dot: CGFloat = 7

    var body: some View {
        Group {
            if waiting {
                Image(systemName: "pause.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tone.caution)
            } else {
                Circle()
                    .fill(Tone.working)
                    .frame(width: Self.dot, height: Self.dot)
                    // Centred on the capitals of the 13 pt name beside it.
                    .alignmentGuide(.firstTextBaseline) { dimensions in dimensions[VerticalAlignment.center] + 4.5 }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A session's name with its mark (tool, folder) after it; the name gives way first.
private struct NameLine: View {
    let name: String
    let marks: RowMarks

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(name)
                .font(.rowName)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            marks.view
        }
    }
}

/// A running time that counts with a rolling digit change.
private struct ElapsedText: View {
    let since: Date
    let now: Date
    var font: Font = .rowTime

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = ElapsedFormatter.string(from: since, to: now)
        Text(text)
            .font(font)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy, value: text)
    }
}

/// A line under a session (a note, a subagent, "+ N more"), set in under the name behind a small
/// turn arrow, with its own time when it has one.
private struct ChildLine<Time: View>: View {
    let text: String
    var lineLimit = 1
    @ViewBuilder let time: () -> Time

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(text)
                .font(.childLine)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            time()
        }
        .padding(.leading, Metrics.childIndent)
        .padding(.vertical, 2)
    }
}

private struct SessionBlock: View {
    let row: PopoverState.SessionRow
    let now: Date
    let marks: RowMarks
    let transition: AnyTransition
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    /// The profile and the process-only note first, then the parts of `SessionRow.note`, in its order.
    private var noteParts: [String] {
        typealias Row = PopoverState.SessionRow
        return marks.noteLines + [
            row.suspended ? Row.suspendedLabel : nil, Row.backgroundShellsLabel(row.activeShellCount),
            Row.idleShellsLabel(row.idleShellCount),
        ].compactMap { $0 }
    }

    private var hasLinesUnder: Bool {
        !noteParts.isEmpty || !row.children.isEmpty || row.hiddenChildrenLabel != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowLayout {
                StatusMark(waiting: false)
            } name: {
                NameLine(name: row.name, marks: marks)
            } time: {
                ElapsedText(since: row.since, now: now)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(marks.spoken(row.accessibilityLabel(now: now)))
            .ownerAppAction(pid: row.pid, onShowApp: onShowApp)

            // The row's label already says the notes.
            ForEach(noteParts, id: \.self) { part in
                ChildLine(text: part, lineLimit: 2) { EmptyView() }
                    .accessibilityHidden(true)
            }

            ForEach(row.children) { child in
                ChildLine(text: child.name) {
                    ElapsedText(since: child.since, now: now, font: .childLine.monospacedDigit())
                }
                .help(child.name)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.current.childAccessibility(
                    name: child.name, elapsed: ElapsedFormatter.string(from: child.since, to: now)))
                .transition(transition)
            }

            if let more = row.hiddenChildrenLabel {
                ChildLine(text: more) { EmptyView() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.current.moreChildrenAccessibility(row.hiddenChildCount))
            }
        }
        .padding(.bottom, hasLinesUnder ? AgentList.rowPadding : 0)
        .padding(.horizontal, AgentList.rowInset)
        .ownerAppClick(pid: row.pid, tooltip: RowMarks.tooltip(name: row.name, cwd: row.cwd), onShowApp: onShowApp)
    }
}

/// A session waiting for you: the name, and under it the words in orange.
private struct WaitingBlock: View {
    let row: PopoverState.WaitingRow
    let now: Date
    let marks: RowMarks
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    var body: some View {
        RowLayout {
            StatusMark(waiting: true)
        } name: {
            VStack(alignment: .leading, spacing: 2) {
                NameLine(name: row.name, marks: marks)
                Text(PopoverState.WaitingRow.detail)
                    .font(.detailLine)
                    .foregroundStyle(Tone.caution)
                    .lineLimit(1)
                if !marks.noteLines.isEmpty {
                    Text(marks.noteLines.joined(separator: " · "))
                        .font(.detailLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } time: {
            ElapsedText(since: row.since, now: now)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marks.spoken(L10n.current.waitingAccessibility(
            name: row.name, elapsed: ElapsedFormatter.string(from: row.since, to: now))))
        .ownerAppAction(pid: row.pid, onShowApp: onShowApp)
        .padding(.horizontal, AgentList.rowInset)
        .ownerAppClick(pid: row.pid, tooltip: RowMarks.tooltip(name: row.name, cwd: row.cwd), onShowApp: onShowApp)
    }
}

/// Nobody listed: one symbol, whether the Mac can sleep, and what the panel is for.
private struct EmptyState: View {
    let standby: PanelModel.Standby

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: standby.canSleep == nil ? "terminal" : "moon.zzz")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            if let canSleep = standby.canSleep {
                Text(canSleep)
                    .font(.rowName)
                    .foregroundStyle(.primary)
            }
            Text(standby.invite)
                .font(.detailLine)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// Live sessions whose state cannot be told: they keep nothing awake.
private struct UncertainLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "questionmark.circle")
                .frame(width: StatusMark.width)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.detailLine)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// What a row carries besides its name and time: its tool when several are present, its Claude
/// Code folder when several are, and whether it is watched by its process only. Decided here so the
/// tests can check it without drawing.
struct RowMarks: Equatable {
    /// The tool's short name; nil unless `PopoverState.showsToolBadges`.
    var badge: String?
    /// The tool, spoken: "Codex"; nil without a badge.
    var toolName: String?
    /// ".claude-work"; nil unless `PopoverState.showsProfiles`.
    var profile: String?
    var processOnly: Bool

    init(kind: AgentKind, source: SessionSource, profile: String?, in state: PopoverState) {
        let strings = L10n.current
        badge = state.showsToolBadges ? strings.agentKindMark(kind) : nil
        toolName = state.showsToolBadges ? strings.agentKindName(kind) : nil
        self.profile = state.showsProfiles ? profile : nil
        processOnly = source == .process
    }

    init(session: PopoverState.SessionRow, in state: PopoverState) {
        self.init(kind: session.kind, source: session.source, profile: session.profile, in: state)
    }

    init(waiting: PopoverState.WaitingRow, in state: PopoverState) {
        // A waiting row is never process-only: a process gives no "waiting" signal.
        self.init(kind: waiting.kind, source: .sessionFile, profile: waiting.profile, in: state)
    }

    /// The line under the name: "watched by its process".
    var noteLines: [String] {
        processOnly ? [L10n.current.processOnlyNote] : []
    }

    /// The one mark after the name. With both a tool and a folder it reads "Claude · work" (the
    /// default folder adds nothing), so the session's name, the row's main information, keeps the
    /// room; a folder is the owner's own name and is cut to `maxMarkLength`.
    var shown: String? {
        switch (badge, profile) {
        case (let badge?, let profile?):
            Self.shortProfile(profile).map { Self.capped("\(badge) · \($0)") } ?? badge
        case (let badge?, nil): badge
        case (nil, let profile?): Self.capped(profile)
        case (nil, nil): nil
        }
    }

    static let maxMarkLength = 16

    /// ".claude-work" -> "work", ".claude" (the default folder) -> nil, ".acme" -> "acme".
    static func shortProfile(_ profile: String) -> String? {
        var short = Substring(profile)
        while short.hasPrefix(".") { short = short.dropFirst() }
        if short.lowercased() == "claude" || short.isEmpty { return nil }
        if short.lowercased().hasPrefix("claude-"), short.count > "claude-".count { short = short.dropFirst("claude-".count) }
        return String(short)
    }

    static func capped(_ text: String) -> String {
        text.count <= maxMarkLength ? text : String(text.prefix(maxMarkLength - 1)) + "…"
    }

    @ViewBuilder var view: some View {
        if let shown { MarkCapsule(text: shown) }
    }

    /// The row's VoiceOver label with the tool, the profile and the process-only note added.
    func spoken(_ label: String) -> String {
        let profileText = profile.map { L10n.current.profileAccessibility($0) }
        return ([label, toolName, profileText, processOnly ? L10n.current.processOnlyNote : nil] as [String?])
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The row's tooltip: the name, and the project folder under it (home shortened to ~).
    static func tooltip(name: String, cwd: String) -> String {
        guard !cwd.isEmpty else { return name }
        return "\(name)\n\((cwd as NSString).abbreviatingWithTildeInPath)"
    }
}

/// A row's tool or folder in a quiet capsule: it names, it does not signal.
private struct MarkCapsule: View {
    let text: String

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(text)
            .font(.rowMark)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Tone.quietFill(opaque: reduceTransparency)))
            .accessibilityHidden(true)
    }
}

private extension View {
    /// VoiceOver: the row's default action and a named one bring the session's app to the front.
    @ViewBuilder func ownerAppAction(pid: Int32, onShowApp: @escaping @MainActor @Sendable (Int32) -> Void) -> some View {
        if pid > 0 {
            accessibilityAddTraits(.isButton)
                .accessibilityHint(L10n.current.showOwnerAppHint)
                .accessibilityAction { onShowApp(pid) }
                .accessibilityAction(named: Text(L10n.current.showOwnerAppAction)) { onShowApp(pid) }
        } else {
            self
        }
    }

    func ownerAppClick(pid: Int32, tooltip: String, onShowApp: @escaping @MainActor @Sendable (Int32) -> Void) -> some View {
        modifier(OwnerAppClick(pid: pid, tooltip: tooltip, onShowApp: onShowApp))
    }
}

/// A click anywhere on a session brings its application to the front; the session takes a quiet
/// rounded fill under the pointer, and its tooltip names the project folder.
private struct OwnerAppClick: ViewModifier {
    let pid: Int32
    let tooltip: String
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                        .fill(Tone.quietFill(opaque: reduceTransparency))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            .onHover { hovering = $0 && pid > 0 }
            .onTapGesture { if pid > 0 { onShowApp(pid) } }
            .help(tooltip)
    }
}
