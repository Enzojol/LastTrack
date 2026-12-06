import LastTrackCore
import SwiftUI

/// The display: the headline in large dots with the level bars beside it, the lit legends, then
/// the tracks (or, with nobody at work, the time window idling on ghost segments).
struct DisplayPanel: View {
    let state: PopoverState
    let model: PanelModel
    let now: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    static let barColumns = 5

    private var levels: [Int] {
        guard state.agentCount > 0 else { return Array(repeating: 1, count: Self.barColumns) }
        if reduceMotion { return Array(Motion.stillLevels.prefix(Self.barColumns)) }
        return Motion.levels(count: Self.barColumns, now: now)
    }

    private func headline(size: CGFloat) -> some View {
        DisplayText(text: model.headline, size: size, weight: 700, color: Palette.vfdCore, blur: 8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                // The board's 19 pt (17 pt with nobody at work), one size down when it would wrap.
                ViewThatFits(in: .horizontal) {
                    headline(size: model.showsTracks ? 19 : 17).fixedSize()
                    headline(size: model.showsTracks ? 17 : 15).fixedSize()
                    headline(size: 15).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(state.headline)
                Spacer(minLength: 0)
                LevelBars(levels: levels)
            }
            .padding(.bottom, model.subline == nil ? 9 : 4)

            if let subline = model.subline {
                ViewThatFits(in: .horizontal) {
                    DisplayText(text: subline, size: 13, weight: 600, color: Palette.vfdDim, blur: 4).fixedSize()
                    DisplayText(text: subline, size: 12, weight: 600, color: Palette.vfdDim, blur: 4).fixedSize()
                    DisplayText(text: subline, size: 12, weight: 600, color: Palette.vfdDim, blur: 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 9)
                .accessibilityHidden(true)
            }

            LegendRow(items: model.legends)

            DottedRule(color: Palette.vfd.opacity(0.28))
                .padding(.top, 11)
                .padding(.bottom, 5)

            if model.showsTracks {
                AgentList(state: state, now: now)
            } else {
                IdleWindow()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 12)
        .background(DisplayGlass(finish: Finish(colorScheme)).equatable())
    }
}

/// Nobody at work: the time window in standby, dashes on ghost segments.
private struct IdleWindow: View {
    var body: some View {
        HStack(spacing: 14) {
            SegmentTime(text: "--", height: 34, unitSize: 17, digitGap: 7)
            SegmentTime(text: "--", height: 34, unitSize: 17, digitGap: 7)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .accessibilityHidden(true)
    }
}

/// The legends above the tracks. Each lights with the tube warm-up when its state turns on.
struct LegendRow: View {
    let items: [PanelModel.LegendItem]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.staticRender) private var staticRender
    @State private var changedAt: [String: Date] = [:]
    @State private var running = false

    private var litKeys: [Bool] { items.map(\.lit) }

    var body: some View {
        TransientClock(running: running) { now in
            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(items, id: \.text) { item in
                    Legend(text: item.text, light: light(item, now: now), tube: item.amber ? .amber : .green)
                }
            }
        }
        .onChange(of: litKeys) { old, new in
            guard !reduceMotion, !staticRender, old.count == new.count else { return }
            let at = Date()
            for (index, item) in items.enumerated() where old[index] != new[index] {
                changedAt[item.text] = at
            }
            running = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Motion.settle))
                running = false
            }
        }
        .accessibilityHidden(true)
    }

    private func light(_ item: PanelModel.LegendItem, now: Date) -> Double {
        guard let at = changedAt[item.text], !reduceMotion else { return item.lit ? 1 : 0 }
        return Motion.lamp(isOn: item.lit, age: now.timeIntervalSince(at))
    }
}
