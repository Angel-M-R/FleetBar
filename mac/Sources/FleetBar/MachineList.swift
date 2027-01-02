import FleetCore
import SwiftUI

/// Drag a row to reorder it. The context menu and VoiceOver actions do the same.
struct MachineList: View {
    private struct Drag: Equatable {
        let id: UUID
        let distance: CGFloat
    }

    @ObservedObject var model: FleetModel
    let now: Date
    // Resets by itself, even when the system cancels the gesture.
    @GestureState private var drag: Drag?
    /// Distance already turned into changes of position.
    @State private var settled: CGFloat = 0

    var body: some View {
        let machines = model.machines
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(machines) { machine in
                    let lifted = drag?.id == machine.id
                    row(machine)
                        .overlay(alignment: .bottom) {
                            if machine.id != machines.last?.id && !lifted { Divider().padding(.horizontal, 13) }
                        }
                        .background {
                            if lifted {
                                Rectangle().fill(Palette.surface).shadow(color: .black.opacity(0.25), radius: 6)
                            }
                        }
                        .offset(y: lifted ? (drag?.distance ?? 0) - settled : 0)
                        .zIndex(lifted ? 1 : 0)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                                .updating($drag) { value, state, _ in
                                    state = Drag(id: machine.id, distance: value.translation.height)
                                },
                            including: machines.count > 1 ? .all : .subviews
                        )
                        .contextMenu {
                            Button("Subir") { model.move(machine.id, by: -1) }
                                .disabled(machine.id == machines.first?.id)
                            Button("Bajar") { model.move(machine.id, by: 1) }
                                .disabled(machine.id == machines.last?.id)
                        }
                        .accessibilityAction(named: "Subir") { model.move(machine.id, by: -1) }
                        .accessibilityAction(named: "Bajar") { model.move(machine.id, by: 1) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: drag) { _, drag in follow(drag) }
    }

    private func row(_ machine: Machine) -> some View {
        MachineRow(
            machine: machine, name: model.name(for: machine),
            condition: model.fleet.condition(of: machine, at: now),
            sample: model.fleet.lastSample(for: machine),
            history: model.fleet.history[machine.id],
            favorite: model.favoriteID == machine.id, fields: model.fields,
            refreshing: model.refreshing
        ) {
            model.selectedID = machine.id
        }
    }

    // Trade places once the row covers half of its neighbor.
    private func follow(_ drag: Drag?) {
        guard let drag else {
            settled = 0
            return
        }
        while true {
            let machines = model.machines
            guard let index = machines.firstIndex(where: { $0.id == drag.id }) else { return }
            let offset = drag.distance - settled
            let step = offset < 0 ? -1 : 1
            guard machines.indices.contains(index + step) else { return }
            let height = PanelLayout.rowHeight(
                fields: model.fields, network: machines[index + step].network != nil)
            guard abs(offset) > height / 2 else { return }
            model.move(drag.id, by: step)
            settled += CGFloat(step) * height
        }
    }
}
