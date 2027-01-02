import CoreImage.CIFilterBuiltins
import FleetCore
import SwiftUI

struct PairingView: View {
    @ObservedObject var pairing: PairingModel
    let now: Date
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch pairing.state {
            case .idle, .preparing:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 240)
            case .code(let invitation): code(invitation)
            case .confirm(let phone): confirm(phone)
            case .authorizing(let phone):
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Autorizando \(phone.name)…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            case .done(let added, let failures): done(added, failures)
            case .failed(let message):
                Label("No se ha añadido el móvil", systemImage: "iphone.slash").font(.headline)
                Text(message).foregroundStyle(.secondary)
                HStack {
                    Button("Mostrar otro código", action: start).keyboardShortcut(.defaultAction)
                    Button("Cerrar") { pairing.cancel() }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func code(_ invitation: PairingInvitation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Añadir móvil", systemImage: "iphone").font(.headline)
            Text("En FleetBar para el móvil, pulsa Escanear desde el Mac y apunta a este código.")
                .foregroundStyle(.secondary)
            if let image = Self.image(invitation.text) {
                // Scanners need dark modules on white, also in dark mode.
                Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .padding(14)
                    .frame(width: 236, height: 236)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("Código QR para añadir el móvil")
            }
            HStack {
                let left = max(0, Int(pairing.expires.timeIntervalSince(now).rounded(.up)))
                Text("Caduca en \(left / 60):\(String(format: "%02d", left % 60)) y sirve una vez")
                    .monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar") { pairing.cancel() }
            }
            Text("El móvil y este Mac deben estar en la misma red o en Tailscale. No compartas el código.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func confirm(_ phone: PairingPhone) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("¿Autorizar \(Text(verbatim: phone.name))?").font(.headline)
            Text(
                "Podrá leer las métricas de estos equipos y cerrar procesos de tu usuario. No podrá abrir una terminal."
            )
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(pairing.targets) { target in
                    Toggle(
                        isOn: Binding(
                            get: { pairing.selection.contains(target.id) },
                            set: { on in
                                if on {
                                    pairing.selection.insert(target.id)
                                } else {
                                    pairing.selection.remove(target.id)
                                }
                            })
                    ) {
                        Text(verbatim: target.alias == nil ? "\(target.name) (este Mac)" : target.name)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            HStack {
                Spacer()
                Button("Rechazar") { pairing.deny() }
                // Not the default button, so Return cannot grant access by accident.
                Button("Autorizar") { Task { await pairing.confirm() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(pairing.selection.isEmpty)
            }
        }
    }

    private func done(_ added: [String], _ failures: [PairingModel.Failure]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                added.isEmpty ? "No se ha añadido ningún equipo" : "Móvil autorizado",
                systemImage: added.isEmpty ? "exclamationmark.triangle" : "checkmark.circle.fill"
            )
            .font(.headline)
            if !added.isEmpty {
                Text(
                    "Ya puede ver: \(Text(verbatim: added.formatted(.list(type: .and).locale(Locale(identifier: "es_ES")))))"
                )
                .foregroundStyle(.secondary)
            }
            ForEach(failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: failure.name).fontWeight(.medium)
                    Text(failure.reason).font(.caption).foregroundStyle(Palette.text(.high))
                }
            }
            HStack {
                if !failures.isEmpty { Button("Mostrar otro código", action: start) }
                Button("Cerrar") { pairing.cancel() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
