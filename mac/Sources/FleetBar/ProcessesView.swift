import FleetCore
import SwiftUI

struct ProcessesView: View {
    @ObservedObject var monitor: ProcessMonitor
    let machine: Machine
    @State private var order: ProcessOrder = .cpu

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if machine.processesSupported != true {
                message(
                    machine.processesSupported == false
                        ? "El agente de este equipo no admite la consulta de procesos."
                        : "La consulta de procesos no está disponible en este equipo.")
            } else {
                switch monitor.state {
                case .idle, .loading:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Consultando procesos…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let issue):
                    message(issue == .unavailable ? "No se pudieron consultar los procesos." : issue.message)
                case .ready(let snapshot):
                    HStack {
                        Text(monitor.paused ? "En pausa" : "Actualizado")
                        Text(snapshot.sampledAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()))
                            .monospacedDigit()
                        Spacer(minLength: 0)
                        Button(action: monitor.togglePause) {
                            Label(
                                monitor.paused ? "Reanudar" : "Pausar",
                                systemImage: monitor.paused ? "play.fill" : "pause.fill")
                        }
                        .controlSize(.small)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    if let notice = monitor.notice {
                        Label(notice, systemImage: "info.circle")
                            .font(.callout).lineLimit(2).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ProcessTable(snapshot: snapshot, order: $order, locked: monitor.ending) { monitor.ask(toEnd: $0) }
                    Text("100 % de CPU equivale a un procesador lógico. La RAM indica la memoria residente.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .disabled(monitor.confirming != nil)
        .accessibilityHidden(monitor.confirming != nil)
        .overlay {
            if let process = monitor.confirming {
                ZStack {
                    Palette.surface.opacity(0.75)
                    EndConfirmation(
                        process: process, ending: monitor.ending, cancel: { monitor.ask(toEnd: nil) },
                        confirm: { Task { await monitor.confirm() } })
                }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// A system alert would take the focus and close the menu bar panel.
private struct EndConfirmation: View {
    let process: ProcessReading
    let ending: Bool
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(process.endRequested ? "¿Forzar el cierre de \(process.name)?" : "¿Cerrar \(process.name)?")
                .font(.headline).lineLimit(3).accessibilityAddTraits(.isHeader)
            Text(
                process.endRequested
                    ? "PID \(String(process.pid)). Sigue abierto después de pedirle que termine. Se cerrará de inmediato, sin guardar nada."
                    : "PID \(String(process.pid)). Se le pedirá que termine. Puedes perder los cambios sin guardar."
            )
            .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancelar", action: cancel).keyboardShortcut(.cancelAction)
                Button(process.endRequested ? "Forzar cierre" : "Cerrar proceso", role: .destructive, action: confirm)
                    .tint(.red).buttonStyle(.borderedProminent)
            }
            .disabled(ending)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 300)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)) }
        .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

enum ProcessOrder { case cpu, memory }

struct ProcessTable: View {
    let snapshot: ProcessSnapshot
    @Binding var order: ProcessOrder
    var locked = false
    var end: (ProcessReading) -> Void = { _ in }

    private var rows: [ProcessReading] { order == .cpu ? snapshot.byCpu : snapshot.byMemory }

    private var closable: Bool { (snapshot.byCpu + snapshot.byMemory).contains(where: \.canEnd) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Proceso").frame(maxWidth: .infinity, alignment: .leading)
                Text("PID").frame(width: 46, alignment: .trailing)
                sortButton("CPU", .cpu, width: 63)
                sortButton("RAM", .memory, width: 66)
                if closable { Color.clear.frame(width: 18, height: 1) }
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Divider()
            if rows.isEmpty {
                Text("No hay procesos en esta muestra.").font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 16)
            }
            ForEach(rows) { process in
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Text(verbatim: process.name)
                            .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            .help(process.name)
                        Text(verbatim: String(process.pid)).font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
                        Text(process.cpuText)
                            .fontWeight(order == .cpu ? .semibold : .regular)
                            .frame(width: 63, alignment: .trailing)
                        Text(process.memoryText)
                            .fontWeight(order == .memory ? .semibold : .regular)
                            .frame(width: 66, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(process.name), PID \(String(process.pid))")
                    .accessibilityValue("CPU \(process.cpuText), memoria \(process.memoryText)")
                    if closable { endButton(process) }
                }
                .font(.system(size: 12).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.9)
                .frame(height: 32)
                Divider()
            }
        }
    }

    @ViewBuilder private func endButton(_ process: ProcessReading) -> some View {
        if process.canEnd {
            let title = process.endRequested ? "Forzar el cierre de \(process.name)" : "Cerrar \(process.name)"
            Button {
                end(process)
            } label: {
                Image(systemName: process.endRequested ? "xmark.octagon.fill" : "xmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(process.endRequested ? Palette.text(.high) : .secondary)
                    .frame(width: 18, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .accessibilityLabel(title)
            .help("\(title)…")
        } else {
            Color.clear.frame(width: 18, height: 1)
        }
    }

    private func sortButton(_ label: String, _ field: ProcessOrder, width: CGFloat) -> some View {
        Button {
            order = field
        } label: {
            HStack(spacing: 3) {
                Image(systemName: order == field ? "arrow.down" : "arrow.up.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
            }
            .frame(width: width, height: 26, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(order == field ? (field == .cpu ? Palette.cpu : Palette.ram) : .secondary)
        .accessibilityLabel("Ordenar por \(label)")
        .accessibilityAddTraits(order == field ? .isSelected : [])
        .help("Mostrar los 10 procesos que más \(label) usan")
    }
}
