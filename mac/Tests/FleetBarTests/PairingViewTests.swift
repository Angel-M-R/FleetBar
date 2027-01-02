import FleetCore
import Foundation
import Network
import SwiftUI
import Testing

@testable import FleetBar

private let targets = [
    PairingModel.Target(id: UUID(), name: "NAS", alias: "nas"),
    PairingModel.Target(id: UUID(), name: "Build Server", alias: "build"),
    PairingModel.Target(id: AgentClient.localID, name: "Studio", alias: nil),
]

@MainActor private func wait(_ done: () -> Bool) async throws {
    for _ in 0..<250 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    #expect(done())
}

@MainActor private func render(_ pairing: PairingModel, _ name: String) throws {
    for scheme in [ColorScheme.light, .dark] {
        let view = PairingView(pairing: pairing, now: .now, start: {})
            .font(.callout).padding(17)
            .frame(width: PanelLayout.width - 20, alignment: .leading)
            .background(Palette.surface)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.height > 100)
        if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
            let url = URL(fileURLWithPath: directory).appending(path: "pairing-\(name)-\(scheme).png")
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

/// Sends what the mobile app would send, with the code read from the screen.
@MainActor private func scan(_ pairing: PairingModel) async throws -> NWConnection {
    try await wait { if case .code = pairing.state { true } else { false } }
    guard case .code(let invitation) = pairing.state else { throw AgentError.unavailable }
    let connection = NWConnection(
        host: "127.0.0.1", port: NWEndpoint.Port(rawValue: invitation.port)!, using: .tcp)
    connection.start(queue: .global())
    connection.send(content: try invitation.request(name: "Pixel 11"), completion: .idempotent)
    try await wait { if case .confirm = pairing.state { true } else { false } }
    return connection
}

@Test(.timeLimit(.minutes(1))) @MainActor func aPhoneOnlyGetsTheChosenMachines() async throws {
    actor Calls {
        var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }
    let calls = Calls()
    let pairing = PairingModel(
        localAccess: { true },
        authorize: { _, target, _ in
            await calls.add(target.name)
            if target.alias == "build" { throw PhoneAccessIssue.agent }
            return PairedHost(name: "", address: "nas.lan", port: 22, user: "ana", fingerprints: ["SHA256:x"])
        })
    pairing.start(targets: targets)
    #expect(pairing.active)
    try await wait { if case .code = pairing.state { true } else { false } }
    try render(pairing, "code")
    let connection = try await scan(pairing)
    defer { connection.cancel() }
    #expect(pairing.targets == targets)
    #expect(pairing.selection == Set(targets.prefix(2).map(\.id)), "this Mac is never preselected")
    #expect(await calls.names.isEmpty, "nothing changes before the confirmation")
    try render(pairing, "confirm")
    await pairing.confirm()
    #expect(await Set(calls.names) == ["NAS", "Build Server"])
    #expect(
        pairing.state
            == .done(
                added: ["NAS"],
                failures: [.init(name: "Build Server", reason: PhoneAccessIssue.agent.message)]))
    #expect(!pairing.active)
    try render(pairing, "done")
}

@Test(.timeLimit(.minutes(1))) @MainActor func rejectingOrClosingAuthorizesNothing() async throws {
    let pairing = PairingModel(
        localAccess: { false },
        authorize: { _, _, _ in
            Issue.record("No host should change")
            throw PhoneAccessIssue.connection
        })
    pairing.start(targets: targets)
    let rejected = try await scan(pairing)
    #expect(pairing.targets.count == 2, "remote login is off on this Mac")
    pairing.deny()
    #expect(pairing.state == .idle)
    await pairing.confirm()
    rejected.cancel()

    pairing.start(targets: targets)
    let left = try await scan(pairing)
    left.cancel()
    try await wait { if case .failed = pairing.state { true } else { false } }
    try render(pairing, "failed")

    let model = FleetModel(pairing: pairing)
    model.showingHosts = true
    pairing.start(targets: targets)
    model.showingHosts = false
    #expect(pairing.state == .idle)
}
