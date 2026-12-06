import LastTrackCore
import SwiftUI

/// The tracks on the display: each working session is a track with a play triangle, its name in
/// dots and its running time in seven segments; its notes, subagents and "+ N more" are indented
/// tracks under a dotted bracket; each session waiting for you is a paused track in amber.
/// Scrolls past about 360 pt.
struct AgentList: View {
    let state: PopoverState
    let now: Date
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
                SessionTrack(row: session, now: now, light: arrival, reduceMotion: reduceMotion)
            }
            if !state.waiting.isEmpty {
                AccessibilityHeader(label: L10n.current.sectionAccessibility(L10n.current.waitingSection, dryRun: false))
            }
            ForEach(Array(state.waiting.enumerated()), id: \.element.id) { index, row in
                TrackSeparator(first: index == 0 && state.sessions.isEmpty)
                WaitingTrack(row: row, now: now, reduceMotion: reduceMotion)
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

    /// The same parts as `SessionRow.note`, in the same order.
    private var noteParts: [String] {
        typealias Row = PopoverState.SessionRow
        return [
            row.suspended ? Row.suspendedLabel : nil, Row.backgroundShellsLabel(row.activeShellCount),
            Row.idleShellsLabel(row.idleShellCount),
        ].compactMap { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TrackRow {
                PlayGlyph()
            } name: {
                DisplayText(text: row.name, size: 14, weight: 700)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(row.name)
            } time: {
                ElapsedSegments(since: row.since, now: now, height: 17, unitSize: 11.5, reduceMotion: reduceMotion)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel(now: now))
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
    }
}

private struct WaitingTrack: View {
    let row: PopoverState.WaitingRow
    let now: Date
    let reduceMotion: Bool

    private var name: some View {
        DisplayText(text: row.name, size: 14, weight: 700)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(row.name)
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
        } time: {
            ElapsedSegments(since: row.since, now: now, height: 17, unitSize: 11.5, reduceMotion: reduceMotion)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.current.waitingAccessibility(
            name: row.name, elapsed: ElapsedFormatter.string(from: row.since, to: now)))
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
