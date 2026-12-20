import SwiftUI

struct PipelineView: View {
    let items: [WorkItem]
    let stages: [Stage]
    let tint: Color

    private let rowHeight: CGFloat = 18
    private var rows: [String: Int] {
        var result: [String: Int] = [:]
        for stage in stages {
            for (index, item) in items.filter({ $0.stage == stage }).enumerated() { result[item.id] = index }
        }
        return result
    }
    private var extraHeight: CGFloat { CGFloat(rows.values.max() ?? 0) * rowHeight }

    var body: some View {
        GeometryReader { geometry in
            let lineY = 48 + extraHeight
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: x(stages.first ?? .commit, width), y: lineY))
                    path.addLine(to: CGPoint(x: x(stages.last ?? .merge, width), y: lineY))
                }
                .stroke(.quaternary, lineWidth: 2)

                ForEach(stages) { stage in
                    StationView(stage: stage, occupied: items.contains { $0.stage == stage })
                        .position(x: x(stage, width), y: lineY)
                    Text(stage.title)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .position(x: x(stage, width), y: lineY + 24)
                }

                ForEach(items) { item in
                    PacketView(item: item, tint: tint)
                        .position(x: x(item.stage, width), y: lineY - 24 - CGFloat(rows[item.id] ?? 0) * rowHeight)
                        .transition(.scale.combined(with: .opacity))
                        .help(description(of: item))
                        .accessibilityLabel("\(item.name), \(item.stage.title): \(description(of: item))")
                }
            }
        }
        .frame(height: 84 + extraHeight)
        .animation(.spring(duration: 1.1, bounce: 0.3), value: items.map { "\($0.id)|\($0.stage.rawValue)|\($0.stalledReason ?? "")" })
    }

    private func description(of item: WorkItem) -> String {
        var parts = [item.stalledReason ?? item.detail]
        if let since = item.since { parts.append(RelativeTime.text(since)) }
        if item.isParked { parts.append("beklemede") }
        return parts.joined(separator: " · ")
    }

    private func x(_ stage: Stage, _ width: CGFloat) -> CGFloat {
        let inset: CGFloat = 38
        let index = stages.firstIndex(of: stage) ?? 0
        return inset + (width - inset * 2) * CGFloat(index) / CGFloat(max(stages.count - 1, 1))
    }
}

private struct StationView: View {
    let stage: Stage
    let occupied: Bool

    var body: some View {
        Image(systemName: stage.symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(occupied ? .primary : .secondary)
            .frame(width: 26, height: 26)
            .background(Circle().fill(.background))
            .overlay(Circle().strokeBorder(occupied ? Color.primary.opacity(0.6) : Color.secondary.opacity(0.4), lineWidth: 1.5))
            .scaleEffect(occupied ? 1.08 : 1)
            .accessibilityHidden(true)
    }
}

private struct PacketView: View {
    let item: WorkItem
    let tint: Color

    private var color: Color {
        if item.stalledReason != nil { return .red }
        return item.isParked ? .secondary : tint
    }

    var body: some View {
        HStack(spacing: 2) {
            if item.stalledReason != nil { Image(systemName: "pause.fill").font(.system(size: 7)) }
            Text(item.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .foregroundStyle(color)
        .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.16)))
        .frame(maxWidth: 70)
        .phaseAnimator(item.stalledReason == nil ? [1.0] : [1.0, 0.45]) { content, opacity in
            content.opacity(opacity)
        } animation: { _ in .easeInOut(duration: 0.9) }
    }
}
