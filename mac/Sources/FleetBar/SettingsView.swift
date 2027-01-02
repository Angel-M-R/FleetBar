import FleetCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: FleetModel
    let now: Date

    private var preview: Machine? {
        let machines = model.machines
        let live = machines.filter { model.fleet.condition(of: $0, at: now) == .live }
        return live.first(where: { $0.network?.lastSpeedTest != nil })
            ?? live.first(where: { $0.network != nil }) ?? live.first ?? machines.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                section("Rendimiento", icon: "cpu", pairs: [(.cpu, .ram), (.cpuTrend, .temperature)])
                Divider()
                section("Disco", icon: "internaldrive", pairs: [(.diskUsage, .diskFree)])
                Divider()
                section("Red", icon: "network", pairs: [(.download, .upload), (.ping, .loss)])
                toggle(.lastTest)
                    .help("Muestra el último resultado guardado. No inicia una prueba.")
                Divider()
                if let machine = preview {
                    Text("Vista previa").font(.headline)
                    MachineRow(
                        machine: machine, name: model.name(for: machine),
                        condition: model.fleet.condition(of: machine, at: now),
                        sample: model.fleet.lastSample(for: machine),
                        history: model.fleet.history[machine.id],
                        favorite: model.favoriteID == machine.id, fields: model.fields,
                        refreshing: model.refreshing
                    )
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                    .padding(.horizontal, -8)
                }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func section(_ title: String, icon: String, pairs: [(RowMetric, RowMetric)]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(pairs.indices, id: \.self) { i in
                HStack(spacing: 4) {
                    toggle(pairs[i].0).frame(maxWidth: .infinity, alignment: .leading)
                    toggle(pairs[i].1).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func toggle(_ field: RowMetric) -> some View {
        Toggle(
            field.title,
            isOn: Binding(
                get: { model.fields.contains(field) },
                set: { on in
                    model.setFields(on ? model.fields.union([field]) : model.fields.subtracting([field]))
                })
        )
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .frame(minHeight: 24)
    }
}
