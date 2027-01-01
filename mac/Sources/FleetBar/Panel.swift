import FleetCore
import ServiceManagement
import SwiftUI

enum PanelLayout {
    static let width: CGFloat = 382
    static let row: CGFloat = 83
    static let networkRow: CGFloat = 22
    static let header: CGFloat = 48
    static let footer: CGFloat = 38

    static func rowHeight(fields: Set<RowMetric>, network: Bool) -> CGFloat {
        let visibleLines = [
            fields.hasMeters, fields.hasDetails, network && fields.hasTraffic, network && fields.contains(.lastTest),
        ].filter { $0 }.count
        return row + CGFloat(visibleLines - 2) * networkRow
    }

    static func size(
        count: Int, availableHeight: CGFloat, networkCount: Int = 0,
        fields: Set<RowMetric> = RowMetric.standard, fullPage: Bool = false
    ) -> NSSize {
        let rows = min(max(count == 0 ? 5 : count, 3), 8)
        let connected = min(rows, networkCount)
        let content =
            rowHeight(fields: fields, network: false) * CGFloat(rows - connected)
            + rowHeight(fields: fields, network: true) * CGFloat(connected)
        // Details and settings have their own scrollers. Toggling a field must
        // never move the settings controls under the pointer.
        let ideal = fullPage ? 525 : content
        return NSSize(width: width, height: min(header + ideal + footer, max(260, availableHeight - 40)))
    }
}

struct IconButton: View {
    private let icon: String
    private let title: String
    private let action: () -> Void
    @State private var hovered = false

    init(_ icon: String, _ title: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .background(.primary.opacity(hovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .help(title)
    }
}

struct Panel: View {
    @ObservedObject var model: FleetModel
    let size: NSSize
    let setLogin: () -> Void
    @State private var showActivity = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 0) {
                header(at: context.date)
                Group {
                    if model.showingHosts {
                        HostsView(model: model, now: context.date)
                    } else if model.showingSettings {
                        SettingsView(model: model, now: context.date)
                    } else if let machine = model.selected {
                        ScrollViewReader { reader in
                            ScrollView {
                                MachineDetail(
                                    model: model, machine: machine, now: context.date,
                                    revealDisks: {
                                        reader.scrollTo(DiskSection.anchor, anchor: .top)
                                    }
                                )
                                .id(machine.id)
                                .frame(minHeight: max(machine.network == nil ? 410 : 525, bodyHeight))
                            }
                        }
                        .id(model.tab)
                        .scrollBounceBehavior(.basedOnSize)
                    } else if model.fleet.machines.isEmpty {
                        empty
                    } else {
                        machineList(at: context.date)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.surface)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.primary.opacity(0.055))
                }
                .padding(.horizontal, 10)
                footer
            }
            .frame(width: size.width, height: size.height)
        }
        .task(id: model.refreshing) {
            showActivity = false
            guard model.refreshing else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            showActivity = true
        }
    }

    private var bodyHeight: CGFloat { size.height - PanelLayout.header - PanelLayout.footer }

    private func header(at now: Date) -> some View {
        HStack(spacing: 8) {
            if model.showingHosts {
                IconButton("chevron.left", "Volver a los equipos") { model.showingHosts = false }
                    .keyboardShortcut("[", modifiers: .command)
                Text("Equipos").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Listo") { model.showingHosts = false }
            } else if model.showingSettings {
                IconButton("chevron.left", "Volver a los equipos") { model.showingSettings = false }
                    .keyboardShortcut("[", modifiers: .command)
                Text("Ajustes de la lista").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Listo") { model.showingSettings = false }
                    .keyboardShortcut(.defaultAction)
            } else if model.selected != nil {
                IconButton("chevron.left", "Volver a los equipos") { model.selectedID = nil }
                    .keyboardShortcut("[", modifiers: .command)
                Picker("Vista del equipo", selection: $model.tab) {
                    Text("Resumen").tag(MachineTab.summary)
                    Text("Procesos").tag(MachineTab.processes)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 174)
            } else {
                Text("FleetBar").font(.system(size: 17, weight: .bold))
                if model.fleet.error != nil {
                    Text("Sin conexión").font(.callout).foregroundStyle(.secondary)
                } else if !model.fleet.machines.isEmpty {
                    let online = model.fleet.onlineCount(at: now)
                    Text("\(online) de \(model.fleet.machines.count) en línea")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !model.showingSettings && !model.showingHosts {
                Spacer()
                if model.selected == nil {
                    IconButton("gearshape", "Ajustes de la lista de equipos") { model.showingSettings = true }
                        .keyboardShortcut(",", modifiers: .command)
                }
                toolbar
            }
        }
        .padding(.leading, model.selected == nil && !model.showingSettings && !model.showingHosts ? 19 : 12)
        .padding(.trailing, 13)
        .frame(height: PanelLayout.header)
    }

    @ViewBuilder private var toolbar: some View {
        IconButton(
            model.keepOpen ? "pin.fill" : "pin",
            model.keepOpen ? "Dejar de mantener abierto" : "Mantener el panel abierto"
        ) {
            model.keepOpen.toggle()
        }
        .foregroundStyle(model.keepOpen ? Color.accentColor : .primary)
        ZStack {
            IconButton("arrow.clockwise", "Actualizar ahora") { model.refresh() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.refreshing)
                .opacity(showActivity ? 0 : 1)
            if showActivity {
                ProgressView().controlSize(.small)
            }
        }
        Menu {
            if let favorite = model.favorite {
                Button("Quitar \(model.name(for: favorite)) de la barra") { model.toggleFavorite(favorite) }
                Divider()
            }
            Toggle(
                "Abrir al iniciar sesión",
                isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { _ in setLogin() }
                ))
            if SMAppService.mainApp.status == .requiresApproval {
                Button("Autorizar en Ajustes del Sistema…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
            Divider()
            Button("Salir de FleetBar") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Opciones de FleetBar")
        .accessibilityLabel("Opciones de FleetBar")
    }

    private func machineList(at now: Date) -> some View {
        let machines = model.machines
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(machines) { machine in
                    MachineRow(
                        machine: machine, name: model.name(for: machine),
                        condition: model.fleet.condition(of: machine, at: now),
                        sample: model.fleet.sample(for: machine, at: now),
                        history: model.fleet.history[machine.id],
                        favorite: model.favoriteID == machine.id, fields: model.fields
                    ) {
                        model.selectedID = machine.id
                    }
                    .overlay(alignment: .bottom) {
                        if machine.id != machines.last?.id { Divider().padding(.horizontal, 13) }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: 12) {
            if let error = model.fleet.error {
                Image(systemName: "exclamationmark.triangle").font(.title2).foregroundStyle(.secondary)
                Text(error.message).font(.headline)
                if error == .setup {
                    Text(
                        "Abre FleetBar.app con su agente incluido. Puedes regenerar la aplicación con el script de compilación."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
                Button("Reintentar") { model.refresh() }.disabled(model.refreshing)
            } else if model.fleet.receivedAt == nil {
                ProgressView().controlSize(.small)
                Text("Consultando equipos…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "server.rack").font(.largeTitle).foregroundStyle(.secondary)
                Text("No hay equipos registrados").font(.headline)
                Text("Añade un equipo desde el botón Equipos.")
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 275)
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 5) {
            if model.showingHosts {
                Text("Las claves y contraseñas las gestiona SSH.")
                Spacer()
            } else if model.showingSettings {
                Text("Se guarda en este Mac")
                Spacer()
                Button("Restaurar valores") { model.setFields(RowMetric.standard) }
                    .disabled(model.fields == RowMetric.standard)
            } else if let error = model.fleet.error, !model.fleet.machines.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(error.message).lineLimit(2).help(error.message)
                Spacer(minLength: 0)
            } else {
                let processes = model.tab == .processes ? model.selected : nil
                Button {
                    model.showingHosts = true
                } label: {
                    Label("Equipos", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .keyboardShortcut("n", modifiers: .command)
                .help("Añadir o quitar equipos SSH")
                Spacer()
                if let processes {
                    if processes.processesSupported == true && processes.status == .online {
                        Text("Hasta 10 procesos")
                    }
                } else if let selected = model.selected {
                    let history = model.fleet.history[selected.id]
                    if let start = history.first, let end = history.last, start.time < end.time {
                        let span = Int(end.time.timeIntervalSince(start.time).rounded())
                        Text("Últimos \(span) s").monospacedDigit().help("Historial en memoria de hasta 5 minutos")
                    } else if !history.isEmpty {
                        Text("Primera muestra")
                    }
                } else if let date = model.fleet.receivedAt {
                    Text(
                        "Actualizado a las \(date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()))"
                    )
                    .monospacedDigit()
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 19)
        .frame(height: PanelLayout.footer)
    }
}
