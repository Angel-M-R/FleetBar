import FleetCore
import SwiftUI

/// Keep every processor on the same clock, including gaps and the first few samples.
struct TrendAxis {
    static let inset: CGFloat = 3
    static let processorMinimum: TimeInterval = 1
    let samples: [Sample]
    let end: Date
    let duration: TimeInterval

    init?(_ samples: [Sample], minimumDuration: TimeInterval = 30) {
        guard let first = samples.first, let last = samples.last else { return nil }
        self.samples = samples
        end = last.time
        duration = max(minimumDuration, last.time.timeIntervalSince(first.time))
    }

    func fraction(at time: Date) -> CGFloat {
        1 - end.timeIntervalSince(time) / duration
    }

    func nearest(to fraction: CGFloat) -> Sample? {
        let target = end.addingTimeInterval((fraction - 1) * duration)
        func distance(_ sample: Sample) -> TimeInterval { abs(sample.time.timeIntervalSince(target)) }
        guard let nearest = samples.min(by: { distance($0) < distance($1) }), distance(nearest) <= 7.5
        else { return nil }
        return nearest
    }
}

/// The compact plot reports the current state. The detailed plot preserves
/// the level of each sample, so an earlier peak stays visible after recovery.
struct Trend: View {
    enum Style: Equatable {
        case detail, sparkline
        case processor(Date?)
    }

    let samples: [Sample]
    let value: KeyPath<Sample, Double?>
    let color: Color
    var style: Style = .detail
    var rateScale: Double?
    @State private var cursorX: CGFloat?

    private var isProcessor: Bool {
        if case .processor = style { return true }
        return false
    }
    private var isTemperature: Bool { value == \.temperature }

    private func tone(for reading: Double?) -> Color {
        if rateScale != nil { return color }
        let level: ReadingLevel = isTemperature ? .temperature(reading) : .utilization(reading)
        return Palette.fill(level, normal: color)
    }

    var body: some View {
        let cursor = cursorX
        let small = style == .sparkline
        let processor = isProcessor
        let plot = Canvas { context, size in
            let minimum = processor ? TrendAxis.processorMinimum : small ? 55.0 : 30.0
            guard let last = samples.last, let axis = TrendAxis(samples, minimumDuration: minimum) else {
                return
            }
            let width = max(1, size.width - 2 * TrendAxis.inset)
            let height = max(0, size.height - 6)
            let bottom = size.height - 3
            if style == .detail {
                for fraction in [0.0, 0.5, 1.0] {
                    var rule = Path()
                    let y = bottom - height * fraction
                    rule.move(to: CGPoint(x: 0, y: y))
                    rule.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(rule, with: .color(.secondary.opacity(0.2)), lineWidth: 0.7)
                }
            }

            var segment = [CGPoint]()
            var stops = [Gradient.Stop]()
            let latestColor = tone(for: last[keyPath: value])
            func drawSegment() {
                guard let start = segment.first, let end = segment.last, let stop = stops.last else { return }
                if segment.count > 1 {
                    var line = Path()
                    line.addLines(segment)
                    var area = line
                    area.addLine(to: CGPoint(x: end.x, y: bottom))
                    area.addLine(to: CGPoint(x: start.x, y: bottom))
                    area.closeSubpath()
                    let ink: GraphicsContext.Shading =
                        small
                        ? .color(latestColor)
                        : .linearGradient(
                            Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
                        )
                    context.drawLayer { layer in
                        layer.opacity = processor ? 0.24 : 0.14
                        layer.fill(area, with: ink)
                    }
                    context.stroke(
                        line, with: ink,
                        style: .init(lineWidth: processor ? 1.15 : small ? 1.4 : 2, lineCap: .round, lineJoin: .round))
                } else {
                    context.fill(
                        Path(ellipseIn: CGRect(x: start.x - 1.5, y: start.y - 1.5, width: 3, height: 3)),
                        with: .color(small ? latestColor : stop.color))
                }
                segment.removeAll(keepingCapacity: true)
                stops.removeAll(keepingCapacity: true)
            }

            var previous: Date?
            var focus: (point: CGPoint, reading: Double, time: Date)?
            for sample in samples {
                if let previous, sample.time.timeIntervalSince(previous) > 15 { drawSegment() }
                previous = sample.time
                guard let reading = sample[keyPath: value] else {
                    drawSegment()
                    continue
                }
                let x = TrendAxis.inset + width * axis.fraction(at: sample.time)
                let ceiling = rateScale ?? (isTemperature ? 130 : 100)
                let y = bottom - height * min(1, max(0, reading / ceiling))
                let point = CGPoint(x: x, y: y)
                segment.append(point)
                stops.append(.init(color: small ? latestColor : tone(for: reading), location: x / size.width))
                if style == .processor(sample.time) {
                    focus = (point, reading, sample.time)
                } else if let cursor, abs(cursor - x) <= max(6, width * 7.5 / axis.duration),
                    focus.map({ abs(cursor - x) < abs(cursor - $0.point.x) }) ?? true
                {
                    focus = (point, reading, sample.time)
                }
            }
            if !small, let end = segment.last, focus == nil || !processor {
                let radius: CGFloat = processor ? 1.6 : 2.5
                context.fill(
                    Path(
                        ellipseIn: CGRect(x: end.x - radius, y: end.y - radius, width: 2 * radius, height: 2 * radius)),
                    with: .color(latestColor))
            }
            drawSegment()

            if let focus {
                let x = focus.point.x
                if processor {
                    context.fill(
                        Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                        with: .color(.primary.opacity(0.35)))
                    let marker = Path(ellipseIn: CGRect(x: x - 2, y: focus.point.y - 2, width: 4, height: 4))
                    context.stroke(marker, with: .color(Palette.surface), lineWidth: 2)
                    context.fill(marker, with: .color(tone(for: focus.reading)))
                    return
                }
                context.fill(
                    Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                    with: .color(.secondary.opacity(0.8)))
                let time = focus.time.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                let number =
                    rateScale != nil
                    ? ReadingText.rate(focus.reading)
                    : isTemperature ? ReadingText.degrees(focus.reading) : ReadingText.percent(focus.reading)
                let label = context.resolve(
                    Text("\(time) · \(number)").font(.caption.monospacedDigit().weight(.semibold)))
                let length = label.measure(in: size).width + 12
                let side = x + length + 8 < size.width ? x + 7 : x - length - 7
                let badge = CGRect(x: max(0, side), y: 0, width: length, height: 18)
                context.fill(Path(roundedRect: badge, cornerRadius: 5), with: .color(Palette.surface))
                context.stroke(
                    Path(roundedRect: badge, cornerRadius: 5), with: .color(.secondary.opacity(0.4)), lineWidth: 0.5)
                context.draw(label, at: CGPoint(x: badge.midX, y: badge.midY))
            }
        }
        .accessibilityHidden(true)
        if style != .detail {
            plot
        } else {
            plot.contentShape(Rectangle()).onContinuousHover { phase in
                switch phase {
                case .active(let point): cursorX = point.x
                case .ended: cursorX = nil
                }
            }
        }
    }
}
