import AgentWakeCore
import SwiftUI

/// Working sessions with their subagents (and their note: suspended, background shells), then
/// waiting sessions. Scrolls past about 360 pt.
/// One timeline drives every elapsed time in the list.
struct AgentList: View {
    let state: PopoverState
    static let maxHeight: CGFloat = 360
    @Environment(\.staticRender) private var staticRender

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if staticRender {
                // ImageRenderer cannot draw a ScrollView: show the top of the list, clipped.
                content(now: timeline.date)
                    .frame(maxHeight: Self.maxHeight, alignment: .top)
                    .clipped()
            } else {
                ViewThatFits(in: .vertical) {
                    content(now: timeline.date)
                    ScrollView(.vertical) { content(now: timeline.date) }
                        .scrollIndicators(.never)
                        .softBottomScrollEdge()
                }
                .frame(maxHeight: Self.maxHeight)
            }
        }
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !state.sessions.isEmpty {
                SectionLabel(title: L10n.current.agentsSection)
                    .padding(.bottom, 5)
                ForEach(state.sessions) { session in
                    SessionRowView(row: session, now: now)
                        .padding(.bottom, 6)
                }
            }
            if !state.waiting.isEmpty {
                SectionLabel(title: L10n.current.waitingSection)
                    .padding(.top, state.sessions.isEmpty ? 0 : 4)
                    .padding(.bottom, 5)
                ForEach(state.waiting) { row in
                    WaitingRowView(row: row, now: now)
                        .padding(.bottom, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SessionRowView: View {
    let row: PopoverState.SessionRow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(row.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Palette.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(row.name)
                Spacer(minLength: 4)
                elapsedText(since: row.since, now: now, size: 12.5, weight: .semibold)
                    .foregroundStyle(Palette.amber)
                    .fixedSize()
            }
            .frame(minHeight: 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel(now: now))

            if let note = row.note {
                Text(note)
                    .font(.system(size: 11, weight: .regular))
                    .italic()
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
            }

            ForEach(Array(row.children.enumerated()), id: \.element.id) { index, child in
                ChildRowView(
                    name: child.name, since: child.since, now: now,
                    isLast: index == row.children.count - 1 && row.hiddenChildrenLabel == nil)
            }
            if let more = row.hiddenChildrenLabel {
                HStack(spacing: 0) {
                    numericText(more, size: 11.5)
                        .foregroundStyle(Palette.tertiary)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .frame(minHeight: 21)
                .background(alignment: .leading) { TreeRail(isLast: true) }
                .accessibilityLabel(L10n.current.moreChildrenAccessibility(row.hiddenChildCount))
            }
        }
    }
}

private struct ChildRowView: View {
    let name: String
    let since: Date
    let now: Date
    let isLast: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(name)
            Spacer(minLength: 4)
            elapsedText(since: since, now: now, size: 11.5, weight: .regular)
                .foregroundStyle(Palette.tertiary)
                .fixedSize()
        }
        .padding(.leading, 18)
        .frame(minHeight: 21)
        .background(alignment: .leading) { TreeRail(isLast: isLast) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.current.childAccessibility(name: name, elapsed: ElapsedFormatter.string(from: since, to: now)))
    }
}

/// The thin rail that ties a subagent to its session, like a ruled line on a time card.
private struct TreeRail: View {
    let isLast: Bool

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let x: CGFloat = 4.5
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: isLast ? size.height / 2 : size.height))
            path.move(to: CGPoint(x: x, y: size.height / 2))
            path.addLine(to: CGPoint(x: x + 6, y: size.height / 2))
            context.stroke(path, with: .color(Palette.hairline.opacity(2.2)), lineWidth: 1)
        }
        .frame(width: 12)
        .accessibilityHidden(true)
    }
}

private struct WaitingRowView: View {
    let row: PopoverState.WaitingRow
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(row.name)
                Text(PopoverState.WaitingRow.detail)
                    .font(.system(size: 11, weight: .regular))
                    .italic()
                    .foregroundStyle(Palette.tertiary)
            }
            Spacer(minLength: 4)
            elapsedText(since: row.since, now: now, size: 11.5, weight: .regular)
                .foregroundStyle(Palette.tertiary)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.current.waitingAccessibility(name: row.name, elapsed: ElapsedFormatter.string(from: row.since, to: now)))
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
