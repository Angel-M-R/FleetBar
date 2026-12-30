import FleetCore
import SwiftUI

extension Sample {
    // Do not attribute a reading to a different processor after a topology change.
    subscript(processor index: Int, count count: Int) -> Double? {
        guard let logicalPercent, logicalPercent.count == count, logicalPercent.indices.contains(index)
        else { return nil }
        return logicalPercent[index]
    }
}

struct LogicalCPUs: View {
    struct Pointer: Equatable {
        let index: Int
        let time: Date?
    }

    let values: [Double?]
    let history: [Sample]
    @State var pointer: Pointer?

    // Even rows for 4, 6, 8, 10 and 16 processors. Cap the width for small virtual machines.
    static func columns(for count: Int) -> Int {
        let rows = max(1, (count + 7) / 8)
        return max(1, (count + rows - 1) / rows)
    }

    var body: some View {
        let columns = Self.columns(for: values.count)
        let dense = columns >= 7
        let gap: CGFloat = dense ? 4 : 6
        let cell = GridItem(.flexible(maximum: 79), spacing: gap)
        let axis = TrendAxis(history, minimumDuration: TrendAxis.processorMinimum)
        let active = pointer.flatMap { values.indices.contains($0.index) ? $0 : nil }
        let selection = active?.time.flatMap { time in history.first { $0.time == time } }
        LazyVGrid(columns: Array(repeating: cell, count: columns), alignment: .leading, spacing: gap) {
            ForEach(values.indices, id: \.self) { index in
                let path = \Sample[processor: index, count: values.count]
                let value = active == nil ? values[index] : selection?[keyPath: path]
                let level = ReadingLevel.utilization(value)
                let shape = RoundedRectangle(cornerRadius: dense ? 5 : 7, style: .continuous)
                shape.fill(.primary.opacity(0.04))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 0) {
                            Text(ReadingText.percent(value))
                                .font(.system(size: dense ? 10.5 : 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Palette.text(level))
                                .lineLimit(1).minimumScaleFactor(0.9)
                                .padding(.top, dense ? 2 : 4)
                            Trend(samples: history, value: path, color: Palette.cpu, style: .processor(selection?.time))
                        }
                    }
                    .clipShape(shape)
                    .overlay {
                        if active?.index == index {
                            shape.strokeBorder(Palette.cpu, lineWidth: 1.5)
                        } else {
                            shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .overlay { trackingArea(index: index, axis: axis) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Procesador lógico \(index + 1)")
                    .accessibilityValue("\(ReadingText.percent(value)), \(level.rawValue)")
            }
        }
        .overlay(alignment: .top) {
            if let active {
                let time = selection?.time.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                Text("Procesador \(active.index + 1) · \(time ?? "Sin muestra")")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 4))
                    .fixedSize()
                    .offset(y: -18)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    // One instant across all tiles, including null values and gaps between heartbeats.
    private func trackingArea(index: Int, axis: TrendAxis?) -> some View {
        GeometryReader { proxy in
            Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let width = max(1, proxy.size.width - 2 * TrendAxis.inset)
                    let fraction = min(1, max(0, (point.x - TrendAxis.inset) / width))
                    // Snap to a heartbeat so moving within it does not redraw the entire grid.
                    let next = Pointer(index: index, time: axis?.nearest(to: fraction)?.time)
                    if pointer != next { pointer = next }
                case .ended:
                    if pointer?.index == index { pointer = nil }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
