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
                    ProcessTable(snapshot: snapshot, order: $order)
                    Text("100 % de CPU equivale a un procesador lógico. La RAM indica la memoria residente.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private func message(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum ProcessOrder { case cpu, memory }

struct ProcessTable: View {
    let snapshot: ProcessSnapshot
    @Binding var order: ProcessOrder

    private var rows: [ProcessReading] { order == .cpu ? snapshot.byCpu : snapshot.byMemory }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Proceso").frame(maxWidth: .infinity, alignment: .leading)
                Text("PID").frame(width: 46, alignment: .trailing)
                sortButton("CPU", .cpu, width: 63)
                sortButton("RAM", .memory, width: 66)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Divider()
            if rows.isEmpty {
                Text("No hay procesos en esta muestra.").font(.callout).foregroundStyle(.secondary)
                    .padding(.vertical, 16)
            }
            ForEach(rows) { process in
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
                .font(.system(size: 12).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.9)
                .frame(height: 32)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(process.name), PID \(String(process.pid))")
                .accessibilityValue("CPU \(process.cpuText), memoria \(process.memoryText)")
                Divider()
            }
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
