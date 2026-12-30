import FleetCore
import Foundation
import Testing

@testable import FleetBar

@Test @MainActor func destinationsSurviveRelaunchAndRemoval() throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = FleetModel(defaults: defaults)
    #expect(model.remotes.isEmpty)
    #expect(!model.addHost("-oInvalid"))
    #expect(model.addHost("studio"))
    #expect(!model.addHost("STUDIO"))
    #expect(model.addHost("build-02"))
    let saved = FleetModel(defaults: defaults)
    #expect(saved.remotes == model.remotes)
    let first = try #require(saved.remotes.first)
    defaults.set(first.id.uuidString, forKey: "favoriteID")
    defaults.set([first.id.uuidString: "Studio"], forKey: "machineNames")
    let next = FleetModel(defaults: defaults)
    #expect(next.favoriteID == first.id)
    next.removeHost(first)
    let after = FleetModel(defaults: defaults)
    #expect(after.remotes.map(\.alias) == ["build-02"])
    #expect(after.favoriteID == nil)
    #expect(after.aliases.isEmpty)
}
