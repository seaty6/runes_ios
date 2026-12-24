import ActivityKit
import WidgetKit
import SwiftUI

@main
struct RunesActivityBundle: WidgetBundle {
    var body: some Widget {
        BandSessionActivity()
        OneAppWidget()
        FourAppsWidget()
    }
}

struct BandSessionActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BandActivityAttributes.self) { context in
            if let score = context.state.score {
                ScoreLockScreen(score: score, connected: context.state.isConnected)
                    .padding().activityBackgroundTint(Color(.secondarySystemBackground))
                    .widgetURL(AppLink.score.running)
            } else {
                HStack(spacing: 14) {
                    ProfileMark(icon: context.state.profileIcon).frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.isStale ? "Open Runes to check status" : context.state.status).font(.subheadline)
                        LinkIndicators(band: context.state.isConnected, mac: context.state.macConnected)
                    }
                    Spacer()
                    BatteryRing(level: context.state.battery, size: 22)
                }.padding().activityBackgroundTint(Color(.secondarySystemBackground))
            }
        } dynamicIsland: { context in
            if let score = context.state.score {
                // Two players show both numbers; more show the player the band is on.
                let focus = score.selected ?? 0
                return DynamicIsland {
                    DynamicIslandExpandedRegion(.bottom) { ScoreRow(score: score) }
                } compactLeading: {
                    if score.selected == nil { Text("\(score.value(0))").monospacedDigit() }
                    else { Circle().fill(ScoreTint.fill(score.tint(focus))).frame(width: 9, height: 9) }
                } compactTrailing: {
                    Text("\(score.value(score.selected ?? 1))").monospacedDigit()
                } minimal: {
                    Text(score.selected == nil ? "\(score.value(0))–\(score.value(1))" : "\(score.value(focus))")
                        .monospacedDigit().minimumScaleFactor(0.6)
                }
                .widgetURL(AppLink.score.running)
            }
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { ProfileMark(icon: context.state.profileIcon).frame(width: 24, height: 24) }
                DynamicIslandExpandedRegion(.trailing) { BatteryRing(level: context.state.battery, size: 22) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.isStale ? "Open Runes to check status" : context.state.status)
                        LinkIndicators(band: context.state.isConnected, mac: context.state.macConnected)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                ProfileMark(icon: context.state.profileIcon).frame(width: 16, height: 16)
            } compactTrailing: {
                BatteryRing(level: context.state.battery, size: 14)
            } minimal: {
                ProfileMark(icon: context.state.profileIcon).frame(width: 16, height: 16)
            }
        }
    }
}

private struct ScoreLockScreen: View {
    let score: ScoreActivityState
    let connected: Bool

    var body: some View {
        VStack(spacing: 6) {
            ScoreRow(score: score)
            if !connected { Text("Band disconnected").font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ScoreRow: View {
    let score: ScoreActivityState

    var body: some View {
        let count = score.names.count
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                // No names: the colour says who. A ring round it marks the player the band changes.
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(ScoreTint.fill(score.tint(index))).frame(width: 9, height: 9)
                            .overlay { if score.selected == index { Circle().stroke(.primary, lineWidth: 1.5).padding(-3.5) } }
                        if let standing = score.standing(index) {
                            Text(standing).font(.caption).monospacedDigit().lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 16)
                    Text(score.value(index))
                        .font(.system(size: count > 4 ? 22 : count > 2 ? 28 : 34, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText())
                    // The points still to win the game, as on the score screen: open rings,
                    // and the last one filled.
                    HStack(spacing: 4) {
                        let left = score.left(index)
                        ForEach(0..<min(left, 6), id: \.self) { _ in
                            Circle().strokeBorder(.primary, lineWidth: 1.2)
                                .background(Circle().fill(.primary).opacity(left == 1 ? 1 : 0))
                                .frame(width: 6, height: 6)
                        }
                    }
                    .frame(height: 12)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([score.name(index), score.value(index), score.standing(index), score.pointName(index)].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }
}

private extension ScoreActivityState {
    func name(_ index: Int) -> String { names.indices.contains(index) ? names[index] : "" }
    func value(_ index: Int) -> String {
        if let labels, labels.indices.contains(index) { return labels[index] }
        return scores.indices.contains(index) ? "\(scores[index])" : "0"
    }
    func standing(_ index: Int) -> String? {
        guard let standings, standings.indices.contains(index), !standings[index].isEmpty else { return nil }
        return standings[index]
    }
    func left(_ index: Int) -> Int { toGo.map { $0.indices.contains(index) ? max(0, $0[index]) : 0 } ?? 0 }
    func pointName(_ index: Int) -> String? {
        guard let pointNames, pointNames.indices.contains(index), !pointNames[index].isEmpty else { return nil }
        return pointNames[index]
    }
    func tint(_ index: Int) -> Int { tints.indices.contains(index) ? tints[index] : index }
}

/// Band battery as a filled ring, no number. Empty track until the band reports a level.
private struct BatteryRing: View {
    let level: Int?
    let size: CGFloat

    var body: some View {
        let fraction = Double(level ?? 0) / 100
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: size * 0.16)
            Circle().trim(from: 0, to: fraction)
                .stroke(Color.white, style: StrokeStyle(lineWidth: size * 0.16, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(level.map { "Band battery \($0) percent" } ?? "Band battery unknown")
    }
}

/// Band and Mac link state: a filled dot when connected, an open ring when not.
private struct LinkIndicators: View {
    let band: Bool
    let mac: Bool

    var body: some View {
        HStack(spacing: 12) {
            item("Band", band)
            item("Mac", mac)
        }
        .font(.caption)
    }

    private func item(_ name: String, _ on: Bool) -> some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().strokeBorder(Color.white.opacity(on ? 1 : 0.5), lineWidth: 1)
                if on { Circle().fill(Color.white) }
            }
            .frame(width: 7, height: 7)
            Text(name).foregroundStyle(on ? Color.primary : Color.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(on ? "connected" : "not connected")")
    }
}

/// The active profile's icon in white, or the Runes mark before a profile is known.
private struct ProfileMark: View {
    let icon: String?
    var body: some View {
        ProfileGlyph(key: icon ?? ProfileIcon.logo, lineWidth: 2).foregroundStyle(Color.white)
    }
}
