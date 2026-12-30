import FleetCore
import Testing

@Test func loadLevelMatchesTheVisiblePercentage() {
    #expect(ReadingLevel.utilization(nil) == .missing)
    #expect(ReadingLevel.utilization(0) == .normal)
    #expect(ReadingLevel.utilization(69.4) == .normal)
    #expect(ReadingLevel.utilization(69.5) == .elevated)
    #expect(ReadingLevel.utilization(75) == .elevated)
    #expect(ReadingLevel.utilization(80) == .high)
    #expect(ReadingLevel.utilization(89.4) == .high)
    #expect(ReadingLevel.utilization(89.5) == .critical)
    #expect(ReadingLevel.utilization(94) == .critical)
    #expect(ReadingLevel.utilization(100) == .critical)
}

@Test func temperatureHasItsOwnScale() {
    #expect(ReadingLevel.temperature(nil) == .missing)
    #expect(ReadingLevel.temperature(52) == .normal)
    #expect(ReadingLevel.temperature(75) == .elevated)
    #expect(ReadingLevel.temperature(85) == .high)
    #expect(ReadingLevel.temperature(95) == .critical)
    #expect(ReadingLevel.temperature(113) == .critical)
}

@Test func diskWarningUsesFreeSpaceNotUtilization() {
    #expect(ReadingLevel.freeSpace(nil) == .missing)
    #expect(ReadingLevel.freeSpace(-1) == .missing)
    for gib in [0.0, 5, 11.9, 12, 17, 20, 20.04] {
        #expect(ReadingLevel.freeSpace(gib) == .critical)
    }
    #expect(ReadingLevel.freeSpace(20.1) == .high)
    #expect(ReadingLevel.freeSpace(30) == .high)
    #expect(ReadingLevel.freeSpace(30.1) == .elevated)
    #expect(ReadingLevel.freeSpace(50) == .elevated)
    #expect(ReadingLevel.freeSpace(50.1) == .normal)
    #expect(ReadingLevel.freeSpace(1024) == .normal)
}
