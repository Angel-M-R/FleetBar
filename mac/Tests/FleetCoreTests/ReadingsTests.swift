import Foundation
import Testing

@testable import FleetCore

private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
private let firstID = UUID()

private func snapshot(
    at seconds: Double = 0, age: Int? = 0, status: Machine.Status = .online,
    ids: [UUID] = [firstID], cpu: Double? = 3.2, temp: Double? = 42.5, disk: Double? = 12.4,
    totalGiB: Double? = nil, reservedGiB: Double? = nil
) throws -> FleetSnapshot {
    let read = epoch.addingTimeInterval(seconds)
    let rows: [[String: Any]] = ids.map { id in
        let processor: [String: Any] = [
            "cores": 16, "temperatureC": temp as Any, "usedPercent": cpu as Any, "load1m": 0.9,
        ]
        return [
            "id": id.uuidString, "name": "Equipo", "os": "linux", "status": status.rawValue,
            "ageSeconds": age as Any,
            "lastHeartbeatAt": age.map { read.addingTimeInterval(-Double($0)).ISO8601Format() } as Any,
            "cpu": processor, "memory": ["totalGiB": 32, "availableGiB": 24, "usedPercent": 25],
            "disk": disk.map {
                ["availableGiB": $0, "totalGiB": totalGiB, "reservedGiB": reservedGiB]
            } as Any,
        ]
    }
    let body: [String: Any] = ["readAt": read.ISO8601Format(), "machines": rows]
    return try FleetSnapshot.decode(JSONSerialization.data(withJSONObject: body))
}

@Test func emptyInventoryAndNoFixedMachineLimit() throws {
    var fleet = LiveFleet()
    fleet.receive(try snapshot(ids: []), at: epoch)
    #expect(fleet.machines.isEmpty)
    let ids = (1...32).map { _ in UUID() }
    fleet.receive(try snapshot(ids: ids), at: epoch)
    #expect(fleet.onlineCount(at: epoch) == 32)
    #expect(fleet.machines.map(\.id) == ids)
    #expect(throws: AgentError.invalidResponse) { try snapshot(ids: [firstID, firstID]) }
}

@Test func localElapsedTimeCountsTowardsFreshness() throws {
    let data = try snapshot(age: 5)
    let machine = try #require(data.machines.first)
    var fleet = LiveFleet()
    let received = epoch.addingTimeInterval(60)
    fleet.receive(data, at: received)
    #expect(fleet.condition(of: machine, at: received.addingTimeInterval(10)) == .live)
    #expect(fleet.sample(for: machine, at: received)?.ram == 25)
    #expect(fleet.sample(for: machine, at: received.addingTimeInterval(11)) == nil)
    #expect(fleet.onlineCount(at: received.addingTimeInterval(600)) == 0)
}

@Test func missingValuesRemainDistinctFromZero() throws {
    let machine = try #require(try snapshot(cpu: 0, temp: nil, disk: nil).machines.first)
    let sample = try #require(Sample(machine))
    #expect(sample.cpu == 0)
    #expect(sample.temperature == nil)
    #expect(sample.freeSpace == nil)
    #expect(sample.diskUsage == nil)
    #expect(ReadingText.degrees(sample.temperature) == "—")
    #expect(ReadingText.percent(sample.cpu) == "0%")
    #expect(ReadingText.percent(0.25) == "<1%")
    #expect(ReadingText.percent(nil) == "—")
    #expect(ReadingText.space(1190.1) == "1,16 TiB")
    #expect(ReadingText.free(0) == "0 GiB libres")
    #expect(ReadingText.free(1) == "1 GiB libre")
    #expect(ReadingText.free(1024) == "1 TiB libre")
}

@Test func invalidValuesDoNotBecomeMeters() throws {
    let machine = try #require(try snapshot(cpu: 112, temp: 0, disk: -5).machines.first)
    let sample = try #require(Sample(machine))
    #expect(sample.cpu == nil)
    #expect(sample.temperature == nil)
    #expect(sample.freeSpace == nil)
    #expect(sample.diskUsage == nil)
}

@Test func diskCapacityFollowsTheMachineAndOnlyLiveReadings() throws {
    let other = UUID()
    let volume = try #require(DiskCapacity(totalGiB: 61.4))
    var fleet = LiveFleet(capacities: [firstID: volume])
    let data = try snapshot(ids: [other, firstID], disk: 17)
    fleet.receive(data, at: epoch)
    let machine = data.machines[1]
    let usage = try #require(fleet.sample(for: machine, at: epoch)?.diskUsage)
    #expect(ReadingText.percent(usage.usedPercent) == "72%")
    #expect(ReadingText.used(usage) == "44,4 de 61,4 GiB usados")
    #expect(fleet.history[firstID].last?.diskUsage == usage)
    #expect(fleet.sample(for: data.machines[0], at: epoch)?.diskUsage == nil)
    #expect(fleet.sample(for: data.machines[0], at: epoch)?.freeSpace == 17)
    #expect(fleet.sample(for: machine, at: epoch.addingTimeInterval(16)) == nil)
    let changed = try snapshot(at: 5, disk: 15)
    fleet.receive(changed, at: epoch)
    #expect(fleet.history[firstID].last?.diskUsage?.usedGiB == 46.4)
    let missing = try snapshot(at: 10, disk: nil)
    fleet.receive(missing, at: epoch)
    #expect(fleet.history[firstID].last?.diskUsage == nil)
}

@Test func serverCapacityTakesPriorityAndReservesAreNotUsage() throws {
    let machine = try #require(try snapshot(disk: 50, totalGiB: 100, reservedGiB: 5).machines.first)
    let usage = try #require(Sample(machine, capacity: DiskCapacity(totalGiB: 80))?.diskUsage)
    #expect(usage.usedGiB == 45)
    #expect(usage.usedPercent == 45)
    #expect(
        ReadingText.disk(free: 50, usage: usage)
            == "45% de uso, 45 de 100 GiB usados, 50 GiB libres (Atención), 5 GiB reservados por el sistema")
    let differentVolume = try #require(try snapshot(disk: 115, totalGiB: 100).machines.first)
    let sample = try #require(Sample(differentVolume, capacity: DiskCapacity(totalGiB: 200)))
    #expect(sample.freeSpace == 115)
    #expect(sample.diskUsage == nil)
    #expect(ReadingText.disk(free: 115, usage: sample.diskUsage) == "115 GiB libres")
}

@Test func noLiveNumbersFromUnavailableHosts() throws {
    let waiting = try #require(try snapshot(age: nil).machines.first)
    let stale = try #require(try snapshot(status: .unresponsive).machines.first)
    let offline = try #require(try snapshot(status: .offline).machines.first)
    #expect(waiting.condition(secondsSinceRead: 0) == .waiting)
    #expect(stale.condition(secondsSinceRead: 0) == .stale)
    #expect(offline.condition(secondsSinceRead: 0) == .offline)
    for machine in [waiting, stale, offline] { #expect(Sample(machine) == nil) }
}

@Test func outageKeepsTheLastReadingsWithoutCountingThemAsLive() throws {
    var fleet = LiveFleet()
    let data = try snapshot()
    let host = try #require(data.machines.first)
    fleet.receive(data, at: epoch)
    fleet.fail(.network)
    #expect(fleet.machines.count == 1)
    #expect(fleet.error == .network)
    #expect(fleet.sample(for: host, at: epoch) == nil)
    #expect(fleet.condition(of: host, at: epoch) == .stale)
    #expect(fleet.lastSample(for: host)?.cpu == 3.2)
    fleet.receive(try snapshot(at: 5), at: epoch.addingTimeInterval(5))
    #expect(fleet.error == nil)
    #expect(fleet.onlineCount(at: epoch.addingTimeInterval(5)) == 1)
}

@Test func offlineHostsKeepTheirLastReadingsUntilRemoved() throws {
    var fleet = LiveFleet()
    fleet.receive(try snapshot(), at: epoch)
    let host = try #require(fleet.machines.first)
    #expect(fleet.condition(of: host, at: epoch.addingTimeInterval(60)) == .stale)
    #expect(fleet.lastSample(for: host)?.ram == 25)
    // An unreachable host has an identity but no metrics.
    let json = """
        {"readAt":"\(epoch.addingTimeInterval(65).ISO8601Format())","machines":[
          {"id":"\(firstID)","name":"Equipo","status":"offline"}]}
        """
    fleet.receive(try FleetSnapshot.decode(Data(json.utf8)), at: epoch.addingTimeInterval(65))
    let offline = try #require(fleet.machines.first)
    #expect(fleet.condition(of: offline, at: epoch.addingTimeInterval(65)) == .offline)
    #expect(fleet.onlineCount(at: epoch.addingTimeInterval(65)) == 0)
    #expect(offline.cpu?.cores == 16)
    #expect(offline.lastHeartbeatAt == epoch)
    #expect(fleet.lastSample(for: offline)?.cpu == 3.2)
    #expect(fleet.history[firstID].count == 1)
    fleet.receive(try snapshot(at: 70, cpu: 8), at: epoch.addingTimeInterval(70))
    #expect(fleet.lastSample(for: offline)?.cpu == 8)
    fleet.receive(try snapshot(at: 75, ids: []), at: epoch.addingTimeInterval(75))
    #expect(fleet.lastSample(for: offline) == nil)
}

@Test(arguments: [
    (-1.0, "hace 0 s"), (59.9, "hace 59 s"), (60, "hace 1 min"), (3600, "hace 1 h"), (172_800, "hace 2 d"),
])
func elapsedTimeUsesTheLargestUnit(_ seconds: Double, _ text: String) {
    #expect(ReadingText.elapsed(since: epoch, at: epoch.addingTimeInterval(seconds)) == text)
}

@Test func historyFollowsHeartbeatsAndExpiresAfterFiveMinutes() throws {
    var history = FleetHistory()
    for seconds in stride(from: 0, through: 400, by: 5) {
        let update = try snapshot(at: Double(seconds))
        history.record(update)
        history.record(update)
    }
    #expect(history[firstID].count == 61)
    #expect(history[firstID].first?.time == epoch.addingTimeInterval(100))
    history.record(try snapshot(at: 410, status: .unresponsive))
    #expect(history[firstID].last?.time == epoch.addingTimeInterval(400))
    history.record(try snapshot(at: 800))
    #expect(history[firstID].count == 1)
    history.record(try snapshot(at: 805, ids: []))
    #expect(history[firstID].isEmpty)
}
