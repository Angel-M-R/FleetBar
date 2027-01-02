import FleetCore
import SwiftUI

private func lossColor(_ value: Double?) -> Color {
    guard let value, value > 0 else { return .secondary }
    return Palette.text(value == 100 ? .critical : .high)
}

struct NetworkSummary: View {
    let network: NetworkReading?
    var fields = RowMetric.standard

    var body: some View {
        let visible = [RowMetric.download, .upload, .ping, .loss].filter(fields.contains)
        HStack(spacing: 5) {
            ForEach(visible) { field in
                if field != visible.first { Spacer(minLength: 0) }
                switch field {
                case .download: rate("arrow.down", network?.rxBytesPerSecond, Palette.download)
                case .upload: rate("arrow.up", network?.txBytesPerSecond, Palette.upload)
                case .ping:
                    Text("Ping \(ReadingText.latency(network?.latencyMs))")
                        .foregroundStyle(.secondary).help("Latencia media al destino configurado en el agente")
                case .loss:
                    Text("Pérd. \(ReadingText.loss(network?.packetLossPercent))")
                        .foregroundStyle(lossColor(network?.packetLossPercent))
                        .help("Pérdida de paquetes en las tres últimas sondas")
                default: EmptyView()
                }
            }
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .frame(height: 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rate(_ icon: String, _ reading: Double?, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).foregroundStyle(color).fontWeight(.bold).frame(width: 13)
            Text(ReadingText.rate(reading)).foregroundStyle(reading == nil ? .secondary : .primary)
        }
        .help(icon == "arrow.down" ? "Bajada actual" : "Subida actual")
    }
}

struct LastTestSummary: View {
    let network: NetworkReading?

    var description: String {
        if network?.speedTestRunning == true { return "Midiendo velocidad…" }
        guard let last = network?.lastSpeedTest else { return "Sin pruebas anteriores" }
        return "Última prueba · \(last.measuredAt.formatted(date: .abbreviated, time: .shortened)) · "
            + "Bajada \(ReadingText.megabits(last.downloadMbps)), subida \(ReadingText.megabits(last.uploadMbps))"
    }

    var body: some View {
        HStack(spacing: 5) {
            Text("Última prueba").foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let last = network?.lastSpeedTest, network?.speedTestRunning != true {
                Image(systemName: "arrow.down").foregroundStyle(Palette.download)
                Text(ReadingText.megabits(last.downloadMbps))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up").foregroundStyle(Palette.upload)
                Text(ReadingText.megabits(last.uploadMbps))
            } else {
                Text(network?.speedTestRunning == true ? "Midiendo…" : "—").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.82).frame(height: 16)
        .help(description)
    }
}

struct NetworkDetail: View {
    @ObservedObject var model: FleetModel
    let machine: Machine
    let network: NetworkReading
    let history: [Sample]
    let now: Date
    var live = true

    private var state: SpeedTestState { model.tests[machine.id] ?? SpeedTestState() }
    private var remaining: Int { model.speedTestWait(for: machine, at: now) }

    var body: some View {
        let scale = history.reduce(1.0) { max($0, $1.download ?? 0, $1.upload ?? 0) }
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 18) {
                traffic("Bajada", "arrow.down", network.rxBytesPerSecond, \.download, Palette.download, scale)
                traffic("Subida", "arrow.up", network.txBytesPerSecond, \.upload, Palette.upload, scale)
            }
            HStack(spacing: 7) {
                Text("Ping").foregroundStyle(.secondary)
                Text(ReadingText.latency(network.latencyMs))
                Spacer()
                Text("Pérdida de paquetes").foregroundStyle(.secondary)
                Text(ReadingText.loss(network.packetLossPercent))
                    .foregroundStyle(lossColor(network.packetLossPercent))
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .help(probeDescription)
            .accessibilityElement(children: .combine)
            if network.speedTestSupported || state.result != nil || network.lastSpeedTest != nil {
                Divider()
                speedTest
            } else {
                Link(
                    "Configurar ping y prueba de velocidad",
                    destination: URL(
                        string: "https://github.com/Angel-M-R/FleetBar/blob/main/README.es.md#red-opcional")!
                )
                .font(.caption)
            }
        }
        .padding(.vertical, 10)
    }

    private var probeDescription: String {
        guard let date = network.probedAt else { return "Sin datos de ping" }
        return "Tres pings al destino configurado cada 30 s · " + date.formatted(date: .omitted, time: .standard)
    }

    private func traffic(
        _ label: String, _ icon: String, _ rate: Double?,
        _ path: KeyPath<Sample, Double?>, _ color: Color, _ scale: Double
    ) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                Image(systemName: icon).foregroundStyle(color).fontWeight(.bold)
                Text(label)
                Spacer(minLength: 1)
                Text(ReadingText.rate(rate)).fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            Trend(samples: history, value: path, color: color, rateScale: scale)
                .frame(height: 32)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .help("Tráfico de la interfaz principal · Escala hasta \(ReadingText.rate(scale))")
    }

    private var speedTest: some View {
        let result = state.latest(network.lastSpeedTest)
        // An old reading cannot tell whether a test is still running.
        let phase = live ? state.displayPhase(for: network, at: now) : state.phase
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Velocidad de Internet").font(.system(size: 13, weight: .medium))
                Spacer()
                if let activity = phase.activity {
                    ProgressView().controlSize(.small)
                    Text(activity).font(.caption)
                } else if network.speedTestSupported {
                    if remaining == 0 {
                        Text("Hasta 1 GiB").font(.caption).foregroundStyle(.secondary)
                    }
                    Button(remaining > 0 ? "Espera \(remaining) s" : "Medir") {
                        Task { await model.runSpeedTest(for: machine.id) }
                    }
                    .controlSize(.small)
                    .disabled(remaining > 0 || !live)
                    .accessibilityHint("Inicia una prueba en \(model.name(for: machine)) de hasta 1 GiB.")
                    .help(
                        "Prueba en \(model.name(for: machine)) con el servidor de pruebas del equipo. Puede consumir hasta 1 GiB y ralentizar la conexión unos segundos."
                    )
                }
            }
            if phase.activity != nil {
                Text(phase == .checking ? "Esperando el resultado del equipo." : "La prueba puede tardar hasta 20 s.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let result {
                HStack(spacing: 15) {
                    Label(ReadingText.megabits(result.downloadMbps), systemImage: "arrow.down")
                        .accessibilityLabel("Bajada \(ReadingText.megabits(result.downloadMbps))")
                    Label(ReadingText.megabits(result.uploadMbps), systemImage: "arrow.up")
                        .accessibilityLabel("Subida \(ReadingText.megabits(result.uploadMbps))")
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                HStack(spacing: 4) {
                    let label = phase == .idle ? "Última prueba" : "Prueba anterior"
                    Text("\(label) · \(result.measuredAt.formatted(date: .abbreviated, time: .shortened))")
                    if let transfer = result.transfer {
                        Text("· \(transfer.summary)")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.9)
                .accessibilityElement(children: .combine)
            } else if phase == .idle {
                Text(network.speedTestSupported ? "Sin pruebas anteriores" : "Prueba no disponible en este equipo")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if case .failed(let error) = phase {
                Text(error).font(.caption).foregroundStyle(Palette.text(.high))
            }
        }
    }
}
