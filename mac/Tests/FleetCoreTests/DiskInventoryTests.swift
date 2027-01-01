import FleetCore
import Foundation
import Testing

private func decodeInventory(_ rows: String, idle: String = "", partial: Bool = false) throws -> DiskInventory {
    let source = """
        {"volumes":[\(rows)],"unmounted":[\(idle)],"partial":\(partial)}
        """
    return try JSONDecoder().decode(DiskInventory.self, from: Data(source.utf8))
}

private let home = """
    {"id":"252:2","disk":"sda","name":"/home","primary":true,
     "totalBytes":107374182400,"availableBytes":18253611008,"reservedBytes":11811160064}
    """
private let data = """
    {"id":"252:1","disk":"sda","name":"Data","primary":false,"totalBytes":429496729600,"availableBytes":0,"reservedBytes":0}
    """
private let idle = #"{"disk":"sdb","totalBytes":137438953472}"#

@Test func partitionsDoNotInflateTheDeviceCount() throws {
    let result = try decodeInventory(home + "," + data, idle: idle)
    #expect(result.diskCount == 2)
    #expect(result.volumes.count == 2)
    #expect(result.unmounted.first?.totalGiB == 128)
    let main = try #require(result.volumes.first)
    #expect(main.primary)
    #expect(main.usage.usedPercent == 72)
    #expect(main.usage.usedGiB == 72)
    #expect(main.availableGiB == 17)
    #expect(ReadingLevel.utilization(main.usage.usedPercent) == .elevated)
    #expect(ReadingLevel.freeSpace(main.availableGiB) == .critical)
    #expect(result.volumes.last?.usage.usedPercent == 100)
    #expect(try decodeInventory(home, partial: true).diskCount == nil)
    #expect(try decodeInventory(home.replacingOccurrences(of: #""sda""#, with: "null")).diskCount == nil)
}

@Test func diskInventoryRejectsInconsistentAndUnboundedReplies() {
    for rows in [
        home + "," + home, home + "," + data.replacingOccurrences(of: "false", with: "true"),
        home.replacingOccurrences(of: "/home", with: "bad\\nname"),
        home.replacingOccurrences(of: "252:2", with: "../bad"),
        home.replacingOccurrences(of: "107374182400", with: "0"),
        home.replacingOccurrences(of: "107374182400", with: "9007199254740992"),
        home.replacingOccurrences(of: "11811160064", with: "107374182400"),
        home.replacingOccurrences(of: "18253611008", with: "-1"),
        home.replacingOccurrences(of: "18253611008", with: "107374182400"),
        (0..<33).map { data.replacingOccurrences(of: "252:1", with: "252:\($0)") }.joined(separator: ","),
    ] {
        #expect(throws: DecodingError.self) { try decodeInventory(rows) }
    }
    #expect(throws: DecodingError.self) { try decodeInventory(home, idle: idle + "," + idle) }
    #expect(throws: DecodingError.self) {
        try decodeInventory(home, idle: idle.replacingOccurrences(of: "137438953472", with: "9007199254740992"))
    }
    #expect(throws: DecodingError.self) {
        try decodeInventory(home, idle: idle.replacingOccurrences(of: "sdb", with: "sda"))
    }
}
