import LastTrackCore
import SwiftUI

/// The tracks on the display: each working session is a track with a play triangle, its name in
/// dots and its running time in seven segments; its notes, subagents and "+ N more" are indented
/// tracks under a dotted bracket; each session waiting for you is a paused track in amber.
/// Scrolls past about 360 pt.
struct AgentList: View {
    let state: PopoverState
    let now: Date
    var onShowApp: @MainActor @Sendable (Int32) -> Void = { _ in }
    static let maxHeight: CGFloat = 360

    @Environment(\.staticRender) private var staticRender
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When each row was first seen while this view existed, for the arrival warm-up. Rows there
    /// from the start count as old.
    @State private var firstSeen: [String: Date] = [:]
    @State private var knownIDs: Set<String>?

    private var rowIDs: [String] {
        state.sessions.flatMap { [$0.id] + $0.children.map(\.id) } + state.waiting.map(\.id)
    }

    var body: some View {
        Group {
            if staticRender {
                // ImageRenderer cannot draw a ScrollView: show the top of the list, clipped.
                content
                    .frame(maxHeight: Self.maxHeight, alignment: .top)
                    .clipped()
            } else {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView(.vertical) { content }
                        .scrollIndicators(.never)
                        .softBottomScrollEdge()
                }
                .frame(maxHeight: Self.maxHeight)
            }
        }
        .onAppear { knownIDs = Set(rowIDs) }
        .onChange(of: rowIDs) { _, ids in
            guard var known = knownIDs else { knownIDs = Set(ids); return }
            let arrived = Date()
            for id in ids where !known.contains(id) {
                firstSeen[id] = arrived
                known.insert(id)
            }
            knownIDs = known
        }
    }

    /// Light of a row that may have just arrived (1 once settled).
    private func arrival(_ id: String) -> Double {
        guard !reduceMotion, let seen = firstSeen[id] else { return 1 }
        return Motion.arrival(age: now.timeIntervalSince(seen))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !state.sessions.isEmpty {
                AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.agentsSection, dryRun: false))
            }
            ForEach(Array(state.sessions.enumerated()), id: \.element.id) { index, session in
                TrackSeparator(first: index == 0)
                SessionTrack(
                    row: session, now: now, light: arrival, reduceMotion: reduceMotion,
                    marks: RowMarks(session: session, in: state), onShowApp: onShowApp)
            }
            if !state.waiting.isEmpty {
                AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.waitingSection, dryRun: false))
            }
            ForEach(Array(state.waiting.enumerated()), id: \.element.id) { index, row in
                TrackSeparator(first: index == 0 && state.sessions.isEmpty)
                WaitingTrack(
                    row: row, now: now, reduceMotion: reduceMotion, marks: RowMarks(waiting: row, in: state),
                    onShowApp: onShowApp)
                    .opacity(arrival(row.id))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The dotted line above every top track but the first.
private struct TrackSeparator: View {
    let first: Bool

    var body: some View {
        if !first {
            DottedRule(color: Palette.vfd.opacity(0.16))
                .padding(.top, 7)
                .padding(.bottom, 8)
        }
    }
}

/// Glyph column, name, time: the board's 16 pt | 1fr | auto grid with 6 pt gaps.
private struct TrackRow<Glyph: View, Name: View, Time: View>: View {
    var height: CGFloat = 23
    /// Top-aligned rows keep the glyph and the time on the first line when the name column
    /// takes two lines.
    var topAligned = false
    @ViewBuilder let glyph: () -> Glyph
    @ViewBuilder let name: () -> Name
    @ViewBuilder let time: () -> Time

    var body: some View {
        if topAligned {
            HStack(alignment: .top, spacing: 6) {
                glyph().frame(width: 16, height: 10).padding(.top, 4)
                name().frame(maxWidth: .infinity, alignment: .leading)
                time()
            }
            .padding(.vertical, 3)
            .frame(minHeight: height)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .center, spacing: 6) {
                glyph().frame(width: 16, height: 10)
                name().frame(maxWidth: .infinity, alignment: .leading)
                time()
            }
            .frame(minHeight: height)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The time column: the elapsed time since `since` in seven segments, with its afterglow.
private struct ElapsedSegments: View {
    let since: Date
    let now: Date
    let height: CGFloat
    let unitSize: CGFloat
    let reduceMotion: Bool

    var body: some View {
        let change = Motion.elapsedChange(since: since, now: now)
        SegmentTime(
            text: change.current, previous: reduceMotion ? nil : change.previous, age: change.age, height: height,
            unitSize: unitSize)
            .fixedSize()
    }
}

private struct ChildBracket: View {
    var body: some View {
        BracketGlyph()
            .frame(width: 16, alignment: .leading)
            .offset(x: 5, y: -3)
    }
}

private struct SessionTrack: View {
    let row: PopoverState.SessionRow
    let now: Date
    let light: (String) -> Double
    let reduceMotion: Bool
    let marks: RowMarks
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    /// The profile and the process-only note first, then the parts of `SessionRow.note`, in its order.
    private var noteParts: [String] {
        typealias Row = PopoverState.SessionRow
        return marks.noteLines + [
            row.suspended ? Row.suspendedLabel : nil, Row.backgroundShellsLabel(row.activeShellCount),
            Row.idleShellsLabel(row.idleShellCount),
        ].compactMap { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TrackRow {
                PlayGlyph()
            } name: {
                HStack(spacing: 6) {
                    DisplayText(text: row.name, size: 14, weight: 700)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    marks.view
                }
            } time: {
                ElapsedSegments(since: row.since, now: now, height: 17, unitSize: 11.5, reduceMotion: reduceMotion)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(marks.spoken(row.accessibilityLabel(now: now)))
            .ownerAppAction(pid: row.pid, onShowApp: onShowApp)
            .opacity(light(row.id))

            // The note's parts (suspended, background commands, idle commands) as dim tracks of
            // their own, as the board draws "1 background command".
            ForEach(noteParts, id: \.self) { part in
                DisplayText(text: part, size: 13, weight: 600, color: Palette.vfdDim, blur: 4)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 22)
                    .padding(.vertical, 3)
                    .frame(minHeight: 21)
                    // A minimum-height frame is flexible: without this, a list under height
                    // pressure squeezes a two-line note into one line's height.
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .topLeading) { ChildBracket().padding(.top, 9) }
                    .accessibilityHidden(true)
            }

            ForEach(row.children) { child in
                TrackRow(height: 21) {
                    ChildBracket()
                } name: {
                    DisplayText(text: child.name, size: 13, weight: 600, color: Palette.vfdDim, blur: 4)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(child.name)
                } time: {
                    ElapsedSegments(since: child.since, now: now, height: 13, unitSize: 10.5, reduceMotion: reduceMotion)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.current.childAccessibility(
                    name: child.name, elapsed: ElapsedFormatter.string(from: child.since, to: now)))
                .opacity(light(child.id))
            }

            if let more = row.hiddenChildrenLabel {
                TrackRow(height: 21) {
                    ChildBracket()
                } name: {
                    DisplayText(text: more, size: 13, weight: 600, color: Palette.vfdDim, blur: 4)
                        .lineLimit(1)
                } time: {
                    EmptyView()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.current.moreChildrenAccessibility(row.hiddenChildCount))
            }
        }
        .ownerAppClick(pid: row.pid, tooltip: RowMarks.tooltip(name: row.name, cwd: row.cwd), onShowApp: onShowApp)
    }
}

private struct WaitingTrack: View {
    let row: PopoverState.WaitingRow
    let now: Date
    let reduceMotion: Bool
    let marks: RowMarks
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    private var name: some View {
        HStack(spacing: 6) {
            DisplayText(text: row.name, size: 14, weight: 700)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            marks.view
        }
    }

    private var tag: some View {
        DisplayText(
            text: PopoverState.WaitingRow.detail, size: 12.5, weight: 600, color: Palette.amber, glowColor: Palette.amberGlow)
            .lineLimit(1)
            .fixedSize()
    }

    var body: some View {
        TrackRow(topAligned: true) {
            PauseGlyph(opacity: reduceMotion ? 1 : Motion.breathe(now: now))
        } name: {
            VStack(alignment: .leading, spacing: 3) {
                // The board sets the words after the name; when both do not fit, they go under it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name.fixedSize()
                        tag
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        tag
                    }
                }
                if !marks.noteLines.isEmpty {
                    DisplayText(text: marks.noteLines.joined(separator: " · "), size: 12.5, weight: 600, color: Palette.vfdDim, blur: 4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } time: {
            ElapsedSegments(since: row.since, now: now, height: 17, unitSize: 11.5, reduceMotion: reduceMotion)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marks.spoken(L10n.current.waitingAccessibility(
            name: row.name, elapsed: ElapsedFormatter.string(from: row.since, to: now))))
        .ownerAppAction(pid: row.pid, onShowApp: onShowApp)
        .ownerAppClick(pid: row.pid, tooltip: RowMarks.tooltip(name: row.name, cwd: row.cwd), onShowApp: onShowApp)
    }
}

/// What a row carries besides its name and time: its tool when several are present, its Claude
/// Code folder when several are, and whether it is watched by its process only. Decided here so the
/// tests can check it without drawing.
struct RowMarks: Equatable {
    /// "CODEX", in the display's manner; nil unless `PopoverState.showsToolBadges`.
    var badge: String?
    /// The tool, spoken: "Codex"; nil without a badge.
    var toolName: String?
    /// ".claude-work"; nil unless `PopoverState.showsProfiles`.
    var profile: String?
    var processOnly: Bool

    init(kind: AgentKind, source: SessionSource, profile: String?, in state: PopoverState) {
        let strings = L10n.current
        badge = state.showsToolBadges ? strings.agentKindBadge(kind) : nil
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

    /// The dim line under the name: "watched by its process".
    var noteLines: [String] {
        processOnly ? [L10n.current.processOnlyNote] : []
    }

    /// The one mark after the name. With both a tool and a folder it reads "CLAUDE · work" (the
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
        if let shown { ToolMark(text: shown) }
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

/// A row's tool, framed like a legend but never lit: it names, it does not signal.
struct ToolMark: View {
    let text: String

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(text)
            .font(Typeface.label.font(size: 10, weight: 600))
            .tracking(0.8)
            .foregroundStyle(Palette.vfdDim)
            .lineLimit(1)
            .fixedSize()
            .padding(.top, 2)
            .padding(.bottom, 1)
            .padding(.horizontal, 4)
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Tube.green.ghost(contrast).opacity(2.4), lineWidth: 1))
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

/// A click anywhere on a session's track brings its application to the front; the track lights
/// faintly under the pointer, and its tooltip names the project folder.
private struct OwnerAppClick: ViewModifier {
    let pid: Int32
    let tooltip: String
    let onShowApp: @MainActor @Sendable (Int32) -> Void

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Palette.vfd.opacity(hovering ? 0.07 : 0))
                    .padding(.horizontal, -4)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 && pid > 0 }
            .onTapGesture { if pid > 0 { onShowApp(pid) } }
            .help(tooltip)
    }
}

private extension View {
    /// The soft scroll edge exists from macOS 26; older systems keep the plain edge.
    @ViewBuilder func softBottomScrollEdge() -> some View {
        if #available(macOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            self
        }
    }
}
