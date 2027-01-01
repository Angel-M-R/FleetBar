import FleetCore
import SwiftUI

struct DiskChevron: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

struct DiskSection: View {
    static let anchor = "disk-volumes"
    @ObservedObject var monitor: DiskMonitor
    @Binding var expanded: Bool
    let supported: Bool
    let free: Double?
    let usage: DiskUsage?
    let retry: () -> Void
    let reveal: () -> Void

    private var inventory: DiskInventory? {
        if case .ready(let inventory) = monitor.state { return inventory }
        return nil
    }

    private var count: String {
        guard let inventory else { return "" }
        let number = inventory.volumes.count
        let volumes = number == 1 ? "1 volumen" : "\(number) volúmenes"
        guard let disks = inventory.diskCount, disks > 0 else { return volumes }
        let devices = disks == 1 ? "1 disco" : "\(disks) discos"
        return number == 0 ? devices : "\(devices) · \(volumes)"
    }

    var body: some View {
        if !supported {
            DiskReading(gib: free, usage: usage, detailed: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    expanded.toggle()
                } label: {
                    Group {
                        if expanded {
                            HStack(spacing: 5) {
                                Image(systemName: "internaldrive")
                                Text("Disco")
                                DiskChevron(expanded: true)
                                Spacer()
                                Text(count).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 20)
                        } else {
                            DiskReading(gib: free, usage: usage, detailed: true, disclosure: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Disco")
                .accessibilityValue(
                    expanded ? "Desplegado, \(count)" : "Contraído, \(ReadingText.disk(free: free, usage: usage))"
                )
                .help(expanded ? "Ocultar los volúmenes" : "Ver los discos y el espacio usado en cada volumen")
                if expanded {
                    if let inventory {
                        rows(inventory)
                    } else if monitor.state == .failed {
                        HStack {
                            Text("No se pudieron leer los discos.")
                            Spacer()
                            Button("Reintentar", action: retry).controlSize(.small)
                        }
                        .font(.callout).padding(.top, 9)
                    } else {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("Consultando discos…").font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.top, 9)
                    }
                }
            }
            .onChange(of: monitor.state) { previous, current in
                // Bring newly revealed rows into view without jumping on later refreshes.
                guard expanded, case .ready = current else { return }
                if case .ready = previous { return }
                reveal()
            }
        }
    }

    private func rows(_ inventory: DiskInventory) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(inventory.volumes) { volume in
                Divider()
                DiskReading(gib: volume.availableGiB, usage: volume.usage, detailed: true, volume: volume)
            }
            ForEach(inventory.unmounted) { unit in
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "externaldrive").accessibilityHidden(true)
                    Text(verbatim: unit.disk).fontWeight(.medium).truncationMode(.middle)
                    Text(ReadingText.space(unit.totalGiB)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Sin montar").foregroundStyle(.secondary).layoutPriority(1)
                }
                .font(.callout).monospacedDigit().lineLimit(1)
                .accessibilityElement(children: .combine)
                .help("La capacidad utilizada solo se conoce en volúmenes montados.")
            }
            if inventory.partial {
                Text("No se pudieron mostrar todas las unidades.").font(.caption).foregroundStyle(.secondary)
            } else if inventory.volumes.isEmpty && inventory.unmounted.isEmpty {
                Text("No se encontraron discos locales.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 9)
    }
}
