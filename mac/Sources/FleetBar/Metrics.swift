import FleetCore
import SwiftUI

/// A neutral turning arc. Warm colors are only for readings that need attention.
struct Spinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Circle().trim(from: 0, to: 0.7)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .padding(0.8)
                .rotationEffect(.degrees(reduceMotion ? -90 : turn * 360))
                .background { Circle().inset(by: 0.8).stroke(Palette.track, lineWidth: 1.6) }
        }
    }
}

struct StatusMark: View {
    let condition: Condition
    var refreshing = false
    private var loading: Bool { refreshing && (condition == .stale || condition == .waiting) }

    var body: some View {
        Group {
            switch condition {
            case .live:
                Circle().fill(Color(nsColor: .systemGreen))
            case .waiting, .stale:
                if loading {
                    Spinner()
                } else {
                    Image(systemName: "clock").foregroundStyle(.secondary).font(.system(size: 10))
                }
            case .offline:
                Circle().strokeBorder(.secondary, lineWidth: 1.6)
            }
        }
        .frame(width: 9, height: 9)
        .help(loading ? "Actualizando…" : condition.rawValue)
        .accessibilityLabel(loading ? "Actualizando" : condition.rawValue)
    }
}

struct UsageBar: View {
    let value: Double?
    let color: Color
    var reservedPercent: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                if let value {
                    if reservedPercent > 0 {
                        Capsule().fill(.secondary.opacity(0.5))
                            .frame(width: proxy.size.width * min(100, value + reservedPercent) / 100)
                    }
                    if value > 0 {
                        Capsule().fill(color)
                            .frame(width: max(2, proxy.size.width * min(100, value) / 100))
                    }
                }
            }
        }
        .frame(height: 5)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: value)
    }
}

struct Meter: View {
    let label: String
    let value: Double?
    let color: Color
    private var level: ReadingLevel { .utilization(value) }

    var body: some View {
        HStack(spacing: 7) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.text(level, normal: .secondary))
                .frame(width: 27, alignment: .leading)
            UsageBar(value: value, color: Palette.fill(level, normal: color))
            HStack(spacing: 1) {
                if level == .critical {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                }
                Text(ReadingText.percent(value))
                    .font(.system(size: 12, weight: level.needsAttention ? .bold : .semibold).monospacedDigit())
            }
            .foregroundStyle(Palette.text(level))
            .minimumScaleFactor(0.9)
            .frame(width: 45, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(ReadingText.percent(value)), \(level.rawValue)")
        .help("\(label) · \(level.rawValue)")
    }
}

struct DiskReading: View {
    let gib: Double?
    var usage: DiskUsage?
    var detailed = false
    var showFree = true
    var disclosure = false
    var volume: DiskInventory.Volume?
    private var title: String {
        guard let volume else { return "Disco" }
        return volume.name == "/" ? "Sistema (/)" : volume.name
    }
    private var description: String {
        guard let volume else { return "Volumen principal" }
        return [title, volume.primary ? "Principal" : nil, volume.disk].compactMap { $0 }.joined(separator: " · ")
    }
    private var usageLevel: ReadingLevel { .utilization(usage?.usedPercent) }
    private var freeLevel: ReadingLevel { .freeSpace(gib) }
    private var summary: String {
        if !showFree { return usage.map { "\(ReadingText.diskPercent($0)) en uso" } ?? "Sin lectura" }
        return ReadingText.disk(free: gib, usage: usage)
    }

    var body: some View {
        Group {
            if detailed, let usage {
                capacityDetail(usage)
            } else {
                compact
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(volume == nil ? "Disco" : description)
        .accessibilityValue(summary)
        .help("\(description) · \(summary)")
    }

    private var compact: some View {
        HStack(spacing: 5) {
            Image(systemName: "internaldrive")
                .foregroundStyle(Palette.text(usage == nil && showFree ? freeLevel : usageLevel, normal: .secondary))
            if detailed {
                Text("Disco").foregroundStyle(Palette.text(freeLevel, normal: .secondary))
                if disclosure { DiskChevron(expanded: false) }
                Spacer()
                alertLabel(freeLevel)
            } else if let usage {
                Text("\(ReadingText.diskPercent(usage)) en uso").fontWeight(.semibold)
                    .foregroundStyle(Palette.text(usageLevel, normal: .secondary))
                if usageLevel == .critical && (!showFree || freeLevel != .critical) { alertMark }
                if showFree { Text("·").foregroundStyle(.secondary) }
            } else if !showFree {
                Text("— en uso").foregroundStyle(.secondary)
            }
            if showFree { freeSpace }
        }
    }

    private func capacityDetail(_ usage: DiskUsage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                if let volume {
                    Text(verbatim: title).fontWeight(.semibold).truncationMode(.middle)
                    if volume.primary {
                        Text("Principal").font(.caption2.weight(.medium))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.primary.opacity(0.08), in: Capsule())
                            .layoutPriority(1)
                    }
                    if let disk = volume.disk {
                        Text(verbatim: disk).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .truncationMode(.middle).frame(maxWidth: 75, alignment: .leading)
                    }
                    Spacer(minLength: 2)
                    if usageLevel == .critical && freeLevel != .critical { alertMark }
                } else {
                    Image(systemName: "internaldrive")
                    Text("Disco")
                    if disclosure { DiskChevron(expanded: false) }
                    Spacer()
                    alertLabel(usageLevel)
                }
                Text(ReadingText.diskPercent(usage))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text(usageLevel))
                    .layoutPriority(2)
            }
            UsageBar(
                value: usage.usedPercent,
                color: Palette.fill(usageLevel, normal: Palette.cpu),
                reservedPercent: usage.capacity.reservedGiB / usage.capacity.totalGiB * 100
            )
            HStack(spacing: 5) {
                Text(ReadingText.used(usage))
                Spacer(minLength: 0)
                freeSpace
            }
            .font(.system(size: 12, weight: .medium))
            .minimumScaleFactor(0.9)
            if volume == nil && usage.capacity.reservedGiB >= 0.05 {
                Text("\(ReadingText.space(usage.capacity.reservedGiB)) reservados por el sistema")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var freeSpace: some View {
        let inGiB = detailed && (usage.map { $0.usedGiB < 1024 } ?? false)
        return HStack(spacing: 5) {
            Text(ReadingText.free(gib, inGiB: inGiB)).fontWeight(freeLevel.needsAttention ? .bold : .medium)
            if freeLevel == .critical { alertMark }
        }
        .foregroundStyle(Palette.text(freeLevel, normal: .secondary))
    }

    @ViewBuilder private func alertLabel(_ level: ReadingLevel) -> some View {
        if level.needsAttention {
            Text(level.rawValue).font(.caption.weight(.medium)).foregroundStyle(Palette.text(level))
        }
    }

    private var alertMark: some View {
        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
            .foregroundStyle(Palette.text(.critical))
    }
}

struct MachineRow: View {
    let machine: Machine
    let name: String
    let condition: Condition
    let sample: Sample?
    let history: [Sample]
    let favorite: Bool
    var fields = RowMetric.standard
    var refreshing = false
    var open: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        if let open {
            Button(action: open) { row }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .accessibilityLabel("\(name), \(condition.rawValue)")
                .accessibilityValue(readingDescription)
                .accessibilityHint("Ver detalle del equipo")
        } else {
            row.accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue(readingDescription)
        }
    }

    private var row: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                StatusMark(condition: condition, refreshing: refreshing)
                Text(name)
                    .font(.system(size: 14, weight: .semibold))
                    .truncationMode(.middle)
                if favorite {
                    Image(systemName: "menubar.rectangle").font(.caption).foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 4)
                // The mark is enough for old readings. Explain the other states.
                if condition == .offline || sample == nil {
                    Text(condition.rawValue).font(.caption).foregroundStyle(.secondary)
                } else if fields.contains(.cpuTrend), history.count > 1 {
                    Trend(
                        samples: Array(history.suffix(12)), value: \.cpu,
                        color: Palette.cpu, style: .sparkline
                    )
                    .frame(width: 67, height: 18)
                    .help("Uso reciente de CPU")
                }
                if open != nil {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(height: 18)
            readings.padding(.leading, 17)
        }
        .lineLimit(1)
        .padding(.horizontal, 13)
        .frame(height: PanelLayout.rowHeight(fields: fields, network: machine.network != nil))
        .contentShape(Rectangle())
        .background(hovered ? Color.primary.opacity(0.055) : .clear)
    }

    @ViewBuilder private var readings: some View {
        if fields.hasMeters || fields.hasDetails
            || (machine.network != nil && (fields.hasTraffic || fields.contains(.lastTest)))
        {
            VStack(spacing: 6) {
                if fields.hasMeters {
                    HStack(spacing: 20) {
                        if fields.contains(.cpu) { Meter(label: "CPU", value: sample?.cpu, color: Palette.cpu) }
                        if fields.contains(.ram) { Meter(label: "RAM", value: sample?.ram, color: Palette.ram) }
                    }
                }
                if fields.hasDetails {
                    HStack(spacing: 6) {
                        if fields.contains(.temperature) {
                            HStack(spacing: 6) {
                                Image(systemName: "thermometer.medium").frame(width: 13)
                                Text(ReadingText.degrees(sample?.temperature))
                            }
                            .foregroundStyle(Palette.text(.temperature(sample?.temperature), normal: .secondary))
                            .help(
                                sample?.temperature == nil
                                    ? "Temperatura de CPU no disponible" : "Temperatura máxima de CPU")
                        }
                        if fields.hasDisk {
                            if fields.contains(.temperature) { Spacer(minLength: 0) }
                            DiskReading(
                                gib: sample?.freeSpace, usage: fields.contains(.diskUsage) ? sample?.diskUsage : nil,
                                showFree: fields.contains(.diskFree))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                }
                if machine.network != nil {
                    if fields.hasTraffic { NetworkSummary(network: sample?.network, fields: fields) }
                    if fields.contains(.lastTest) { LastTestSummary(network: sample?.network) }
                }
            }
        }
    }

    var readingDescription: String {
        guard let sample else { return "Sin lecturas recientes" }
        let temperature = sample.temperature == nil ? "sin sensor" : ReadingText.degrees(sample.temperature)
        let cpu = "\(ReadingText.percent(sample.cpu)), \(ReadingLevel.utilization(sample.cpu).rawValue)"
        let ram = "\(ReadingText.percent(sample.ram)), \(ReadingLevel.utilization(sample.ram).rawValue)"
        var readings: [String] = []
        if fields.contains(.cpu) || (fields.contains(.cpuTrend) && history.count > 1) { readings.append("CPU \(cpu)") }
        if fields.contains(.ram) { readings.append("RAM \(ram)") }
        if fields.contains(.temperature) { readings.append("Temperatura \(temperature)") }
        if fields.contains(.diskFree) {
            let usage = fields.contains(.diskUsage) ? sample.diskUsage : nil
            readings.append("Disco " + ReadingText.disk(free: sample.freeSpace, usage: usage))
        } else if fields.contains(.diskUsage) {
            let percent = sample.diskUsage.map(ReadingText.diskPercent) ?? ReadingText.missing
            readings.append(
                "Disco \(percent) en uso, \(ReadingLevel.utilization(sample.diskUsage?.usedPercent).rawValue)")
        }
        if let n = sample.network {
            if fields.contains(.download) { readings.append("Bajada \(ReadingText.rate(n.rxBytesPerSecond))") }
            if fields.contains(.upload) { readings.append("Subida \(ReadingText.rate(n.txBytesPerSecond))") }
            if fields.contains(.ping) { readings.append("Ping \(ReadingText.latency(n.latencyMs))") }
            if fields.contains(.loss) {
                readings.append("Pérdida de paquetes \(ReadingText.loss(n.packetLossPercent))")
            }
            if fields.contains(.lastTest) { readings.append(LastTestSummary(network: n).description) }
        }
        return readings.joined(separator: ", ")
    }
}
