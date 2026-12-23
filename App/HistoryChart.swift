import SwiftUI

/// Used memory over time. Every column is stacked from the same parts and shades as the bar above it.
struct HistoryChart: View {
    let columns: [HistoryColumn]
    let range: HistoryRange
    let total: UInt64
    @State private var pointed: Date?

    private static let parts: [MemoryPart] = [.app, .wired, .compressed]
    private static let axisWidth: CGFloat = 46
    private static let tooltipWidth: CGFloat = 196

    var body: some View {
        GeometryReader { proxy in
            let plot = CGRect(
                x: Self.axisWidth, y: 7, width: max(proxy.size.width - Self.axisWidth, 1), height: max(proxy.size.height - 27, 1)
            )
            let step = plot.width / CGFloat(max(columns.count, 1))
            let index = columns.firstIndex { $0.start == pointed && $0.sample != nil }
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: context, plot: plot, step: step, pointed: index) }
                labels(plot)
                if columns.dropLast(columns.count / 4).allSatisfy({ $0.sample == nil }) {
                    Text("This chart fills in while the app is open")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Ink.quiet)
                        .padding(.horizontal, 8)
                        .background(Ink.card)
                        .frame(width: plot.width, height: plot.height)
                        .offset(x: plot.minX, y: plot.minY)
                }
                if let index, let sample = columns[index].sample {
                    let center = plot.minX + (CGFloat(index) + 0.5) * step
                    let isRight = center + 12 + Self.tooltipWidth < proxy.size.width
                    HistoryTooltip(sample: sample, time: time(of: columns[index]))
                        .frame(width: Self.tooltipWidth)
                        .offset(x: isRight ? center + 12 : center - 12 - Self.tooltipWidth)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, point.x >= plot.minX {
                    let index = Int((point.x - plot.minX) / step)
                    pointed = columns.indices.contains(index) ? columns[index].start : nil
                } else {
                    pointed = nil
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Used memory, last \(range.rawValue)")
        .accessibilityValue(spoken)
    }

    private func draw(in context: GraphicsContext, plot: CGRect, step: CGFloat, pointed: Int?) {
        for tick in ticks {
            let y = height(of: tick, plot).rounded() + 0.5
            context.fill(Path(CGRect(x: plot.minX, y: y - 0.5, width: plot.width, height: 1)), with: .color(Ink.line))
        }
        for (index, column) in columns.enumerated() {
            guard let sample = column.sample else { continue }
            let solid = context
            var context = context
            if let pointed, pointed != index { context.opacity = 0.35 }
            let x = plot.minX + CGFloat(index) * step + 1
            let width = max(step - 2, 1)
            let values = [sample.app, sample.wired, sample.compressed].map { CGFloat($0) / CGFloat(max(total, 1)) * plot.height }
            var bottom = plot.maxY
            for (part, value) in zip(Self.parts, values) where value > 0 {
                let isTop = part == .compressed
                // Two points of card colour between the parts instead of an outline.
                let rect = CGRect(x: x, y: bottom - value + (isTop ? 0 : 2), width: width, height: max(value - (isTop ? 0 : 2), 0.5))
                let shape = UnevenRoundedRectangle(
                    topLeadingRadius: isTop ? min(3, width / 2) : 0, topTrailingRadius: isTop ? min(3, width / 2) : 0
                )
                // Solid card colour first, so grid lines do not shine through a faded column.
                if context.opacity < 1 { solid.fill(shape.path(in: rect), with: .color(Ink.card)) }
                context.fill(shape.path(in: rect), with: .color(part.color))
                bottom -= value
            }
        }
    }

    private func labels(_ plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { tick in
                Text(tick == ticks.last ? "\(tick) GB" : "\(tick)")
                    .frame(width: Self.axisWidth - 6, height: 14, alignment: .trailing)
                    .offset(y: height(of: tick, plot) - 7)
            }
            HStack {
                Text(columns.first?.start ?? .now, format: .dateTime.hour().minute())
                Spacer()
                Text(columns[columns.count / 2].start, format: .dateTime.hour().minute())
                Spacer()
                Text("Now")
            }
            .frame(width: plot.width, height: 14)
            .offset(x: plot.minX, y: plot.maxY + 6)
        }
        .font(.system(size: 10, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Ink.quiet)
    }

    /// Round steps in gigabytes: 0, 12, 24, 36 for a 36 GB Mac.
    private var ticks: [Int] {
        let gigabytes = Int((Double(total) / 1_073_741_824).rounded())
        let count = gigabytes % 3 == 0 ? 3 : 4
        return (0...count).map { gigabytes * $0 / count }
    }

    private func height(of gigabytes: Int, _ plot: CGRect) -> CGFloat {
        plot.maxY - CGFloat(gigabytes) * 1_073_741_824 / CGFloat(max(total, 1)) * plot.height
    }

    private func time(of column: HistoryColumn) -> String {
        let format = Date.FormatStyle.dateTime.hour().minute()
        switch range {
        case .tenMinutes: return column.start.formatted(format.second())
        case .hour: return column.start.formatted(format)
        case .day: return "\(column.start.formatted(format)) – \(column.start.addingTimeInterval(range.columnLength).formatted(format))"
        }
    }

    private var spoken: String {
        let samples = columns.compactMap(\.sample)
        guard let last = samples.last, let fullest = samples.max(by: { $0.used < $1.used }) else { return "Nothing recorded yet" }
        return "Now \(Bytes.text(last.used)), highest \(Bytes.text(fullest.used)) at \(fullest.time.formatted(.dateTime.hour().minute()))"
    }
}

private struct HistoryTooltip: View {
    let sample: HistorySample
    let time: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(time)
                .foregroundStyle(Ink.quiet)
            Text("\(Bytes.text(sample.used)) used")
                .font(.system(size: 15, weight: .heavy))
            row("Apps", sample.app, MemoryPart.app.color)
            row("Wired", sample.wired, MemoryPart.wired.color)
            row("Compressed", sample.compressed, MemoryPart.compressed.color)
            if sample.swap > 0 { row("Swap", sample.swap, nil) }
            Ink.line
                .frame(height: 1)
                .padding(.vertical, 2)
            // By place, because two groups can have the same name.
            ForEach(sample.top.indices, id: \.self) { row(sample.top[$0].name, sample.top[$0].ram, nil) }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Ink.text)
        .monospacedDigit()
        .padding(11)
        .background(Ink.raised, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line))
    }

    private func row(_ name: String, _ bytes: UInt64, _ color: Color?) -> some View {
        HStack(spacing: 6) {
            if let color {
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: 10)
            }
            Text(name)
                .foregroundStyle(Ink.quiet)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(Bytes.text(bytes))
        }
    }
}
