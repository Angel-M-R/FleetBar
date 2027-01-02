import FleetCore
import SwiftUI

struct MachineDetail: View {
    @ObservedObject var model: FleetModel
    let machine: Machine
    let now: Date
    @State var cpuExpanded = false
    var revealDisks: () -> Void = {}
    @State private var editing = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    private var sample: Sample? { model.fleet.lastSample(for: machine) }
    private var condition: Condition { model.fleet.condition(of: machine, at: now) }
    private var history: [Sample] { model.fleet.history[machine.id] }
    private var pinned: Bool { model.favoriteID == machine.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            identity
            Divider()
            if sample == nil || (model.tab == .processes && condition != .live) {
                VStack(spacing: 10) {
                    Image(systemName: condition == .offline ? "network.slash" : "clock")
                        .font(.title).foregroundStyle(.secondary)
                    Text(condition.rawValue).font(.headline)
                    if let seen = machine.lastHeartbeatAt {
                        Text("Última señal el \(seen.formatted(date: .abbreviated, time: .standard))")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.tab == .processes {
                ProcessesView(monitor: model.processes, machine: machine)
            } else {
                chart(
                    "CPU", \.cpu, color: Palette.cpu, reading: ReadingText.percent(sample?.cpu),
                    caption: cpuInfo)
                if cpuExpanded {
                    if let values = sample?.logicalPercent {
                        LogicalCPUs(values: values, history: history)
                            .padding(.top, 12)
                            .padding(.bottom, 10)
                    } else {
                        Text("El agente aún no envía la carga individual.")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.bottom, 10)
                    }
                }
                Divider()
                chart(
                    "Memoria", \.ram, color: Palette.ram, reading: ReadingText.percent(sample?.ram),
                    caption: memoryInfo)
                Divider()
                chart(
                    "Temperatura de CPU", \.temperature, color: Palette.temperature,
                    reading: ReadingText.degrees(sample?.temperature),
                    caption: sample?.temperature == nil ? "Sensor no disponible" : "Máxima entre los sensores")
                Divider()
                DiskSection(
                    monitor: model.disks, expanded: $model.showingDisks,
                    supported: machine.disksSupported == true && condition == .live,
                    free: sample?.freeSpace, usage: sample?.diskUsage, retry: model.refresh, reveal: revealDisks
                )
                .font(.system(size: 13, weight: .medium))
                .padding(.vertical, 10)
                .fixedSize(horizontal: false, vertical: true)
                .id(DiskSection.anchor)
                if let network = sample?.network {
                    Divider()
                    NetworkDetail(
                        model: model, machine: machine, network: network, history: history, now: now,
                        live: condition == .live
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 15)
    }

    private var identity: some View {
        HStack(spacing: 9) {
            if editing {
                TextField(machine.name, text: $name)
                    .focused($nameFocused)
                    .onSubmit(saveName)
                    .onExitCommand { editing = false }
                Button("Guardar", action: saveName).controlSize(.small)
                Button("Cancelar") { editing = false }.controlSize(.small)
            } else {
                StatusMark(condition: condition, refreshing: model.refreshing)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.name(for: machine)).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                IconButton("pencil", "Cambiar el nombre solo en este Mac") {
                    name = model.name(for: machine)
                    editing = true
                    nameFocused = true
                }
                IconButton("menubar.rectangle", pinned ? "Quitar CPU de la barra" : "Mostrar CPU en la barra") {
                    model.toggleFavorite(machine)
                }
                .foregroundStyle(pinned ? Color.accentColor : .primary)

            }
        }
        .frame(height: sample?.network == nil ? 60 : 54)
    }

    private var subtitle: String {
        var components = [machine.operatingSystem]
        if model.name(for: machine) != machine.name { components.insert(machine.name, at: 0) }
        if condition != .live, let seen = machine.lastHeartbeatAt {
            components.append("Última señal \(ReadingText.elapsed(since: seen, at: now))")
        }
        return components.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func saveName() {
        model.rename(machine, to: name)
        editing = false
    }

    private var cpuInfo: String {
        guard let cpu = machine.cpu else { return "Sin lectura" }
        var result = cpu.cores == 1 ? "1 procesador lógico" : "\(cpu.cores) procesadores lógicos"
        if let load = cpu.load1m { result += " · carga 1 min \(ReadingText.number(load, digits: 2))" }
        return result
    }

    private var memoryInfo: String {
        guard let ram = machine.memory else { return "Sin lectura" }
        return "\(ReadingText.space(ram.availableGiB)) disponibles de \(ReadingText.space(ram.totalGiB))"
    }

    private func chart(
        _ title: String, _ path: KeyPath<Sample, Double?>, color: Color,
        reading: String, caption: String
    ) -> some View {
        let current = sample?[keyPath: path]
        let level: ReadingLevel = path == \.temperature ? .temperature(current) : .utilization(current)
        let isCPU = path == \.cpu
        let heading = VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .medium))
                if isCPU {
                    Image(systemName: cpuExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Spacer()
                if level.needsAttention {
                    Text(level.rawValue).font(.caption.weight(.medium)).foregroundStyle(Palette.text(level))
                }
                Text(reading).font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.text(level))
            }
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        return VStack(alignment: .leading, spacing: 2) {
            if isCPU {
                Button {
                    cpuExpanded.toggle()
                } label: {
                    heading.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("CPU, \(caption)")
                .accessibilityValue("\(reading), \(cpuExpanded ? "desplegado" : "contraído")")
                .help(
                    cpuExpanded
                        ? "Ocultar el desglose. El total combina los tiempos de actividad de todos los procesadores."
                        : "Ver las gráficas de cada procesador lógico.")
            } else {
                heading.accessibilityElement(children: .combine)
            }
            Trend(samples: history, value: path, color: color)
                .frame(minHeight: sample?.network == nil ? 28 : 21, maxHeight: 55)
                .padding(.top, 4)
        }
        .frame(maxHeight: .infinity)
        .padding(.vertical, sample?.network == nil ? 7 : 6)
    }
}
