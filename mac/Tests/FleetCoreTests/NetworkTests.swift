import Foundation
import Testing

@testable import FleetCore

private func snapshot(_ network: String, second: Int = 0) throws -> FleetSnapshot {
    let time = Date(timeIntervalSince1970: 1_767_225_600 + Double(second)).ISO8601Format()
    return try FleetSnapshot.decode(
        Data(
            """
            {"readAt":"\(time)", "machines":[
                {"id":"00000000-0000-4000-8000-000000000001","name":"equipo","status":"online",
                 "lastHeartbeatAt":"\(time)","ageSeconds":0,"cpu":{"cores":8,"usedPercent":73},"network":\(network)}
            ]}
            """.utf8))
}

@Test func liveNetworkValuesExpireWithTheHeartbeatAndLeaveGaps() throws {
    let data = """
        {"rxBytesPerSecond":1230000,"txBytesPerSecond":0,"latencyMs":null,"packetLossPercent":100,
         "probedAt":"2026-01-01T00:00:00.201Z","speedTestSupported":true,"speedTestRunning":false,
         "lastSpeedTest":{"downloadMbps":93.2,"uploadMbps":8.21,"measuredAt":"2025-12-25T18:24:11Z"}}
        """
    var fleet = LiveFleet()
    let then = Date.now
    let snapshotWithNetwork = try snapshot(data)
    fleet.receive(try snapshot("null", second: -5), at: then.addingTimeInterval(-5))
    fleet.receive(snapshotWithNetwork, at: then)
    let machine = try #require(fleet.machines.first)
    let sample = try #require(fleet.sample(for: machine, at: then))
    #expect(sample.download == 1_230_000)
    #expect(sample.upload == 0)
    #expect(sample.network?.latencyMs == nil)
    #expect(sample.network?.packetLossPercent == 100)
    #expect(sample.network?.speedTestSupported == true)
    #expect(sample.network?.lastSpeedTest?.transfer == nil)
    #expect(sample.network?.lastSpeedTest?.downloadMbps == 93.2)
    #expect(fleet.history[machine.id].map(\.download) == [nil, 1_230_000])
    #expect(fleet.sample(for: machine, at: then.addingTimeInterval(16)) == nil)
}

@Test func invalidNetworkFieldsDoNotBreakOtherReadings() throws {
    let data = """
        {"rxBytesPerSecond":-8,"txBytesPerSecond":"private","latencyMs":-2,"packetLossPercent":110,
        "probedAt":"bad","lastSpeedTest":{},"speedTestSupported":"true"}
        """
    let machine = try #require(try snapshot(data).machines.first)
    let sample = try #require(Sample(machine))
    #expect(sample.cpu == 73)
    #expect(sample.download == nil)
    #expect(sample.upload == nil)
    #expect(sample.network?.latencyMs == nil)
    #expect(sample.network?.packetLossPercent == nil)
    #expect(sample.network?.speedTestSupported == false)
    #expect(sample.network?.lastSpeedTest == nil)
}

@Test func trafficAndInternetSpeedUseDistinctUnits() {
    #expect(ReadingText.rate(nil) == "—")
    #expect(ReadingText.rate(0) == "0 B/s")
    #expect(ReadingText.rate(145) == "145 B/s")
    #expect(ReadingText.rate(855_100) == "855 kB/s")
    #expect(ReadingText.rate(999_999) == "1 MB/s")
    #expect(ReadingText.rate(12_440_000) == "12,4 MB/s")
    #expect(ReadingText.rate(1_000_000_000) == "1 GB/s")
    #expect(ReadingText.latency(2.4) == "2,4 ms")
    #expect(ReadingText.loss(33.3) == "33,3%")
    #expect(ReadingText.megabits(988.23) == "988,2 Mbps")
    #expect(ReadingText.megabits(0.01) == "0,01 Mbps")
}
