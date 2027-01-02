import FleetCore
import SwiftUI

struct HostsView: View {
    @ObservedObject var model: FleetModel
    let now: Date
    @State private var alias = ""
    @State private var invalid = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Este Mac", systemImage: "laptopcomputer").font(.headline)
                Text("El agente local viene incluido con FleetBar.")
                    .foregroundStyle(.secondary)
                Divider()
                Label("Añadir por SSH", systemImage: "plus.circle").font(.headline)
                Text(
                    "Instala el agente remoto y comprueba la conexión en Terminal. Escribe el mismo alias que usas con ssh."
                )
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
                HStack {
                    TextField("Alias SSH, por ejemplo, studio", text: $alias).onSubmit(add)
                    Button("Añadir", action: add).disabled(alias.isEmpty)
                }
                if invalid {
                    Text(
                        "Usa un nombre SSH único, sin espacios ni usuario. Configura el usuario y el puerto en ~/.ssh/config."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Palette.text(.high))
                }
                Link(
                    "Guía de instalación",
                    destination: URL(string: "https://github.com/Angel-M-R/FleetBar/blob/main/README.es.md")!)
                Divider()
                Text("Equipos remotos").font(.headline)
                if model.remotes.isEmpty {
                    Text("Aún no has añadido equipos remotos.").foregroundStyle(.secondary)
                }
                ForEach(model.remotes) { host in
                    let machine = model.machines.first { $0.id == host.id }
                    let state = machine.map { model.fleet.condition(of: $0, at: now) } ?? .waiting
                    HStack(spacing: 8) {
                        StatusMark(condition: state, refreshing: model.refreshing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: host.alias).lineLimit(1).truncationMode(.middle)
                            Text(state.rawValue).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Quitar") { model.removeHost(host) }
                            .controlSize(.small)
                            .accessibilityLabel("Quitar \(host.alias) de FleetBar")
                    }
                }
                if !model.remotes.isEmpty {
                    Text("Quitar un equipo lo elimina de esta lista. El agente remoto sigue instalado.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(17)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func add() {
        invalid = !model.addHost(alias.trimmingCharacters(in: .whitespacesAndNewlines))
        if !invalid { alias = "" }
    }
}
