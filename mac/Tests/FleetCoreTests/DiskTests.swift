import FleetCore
import Testing

@Test func invalidCapacityIsNotUsed() throws {
    for gib in [0.0, -1, .nan, .infinity] {
        #expect(DiskCapacity(totalGiB: gib) == nil)
    }
    for reserve in [-1.0, 40, 100, .nan, .infinity] {
        #expect(DiskCapacity(totalGiB: 40, reservedGiB: reserve) == nil)
    }
    let capacity = try #require(DiskCapacity(totalGiB: 40, reservedGiB: 2))
    for gib in [-1.0, 38.1, 40, 80, .nan, .infinity] {
        #expect(capacity.usage(availableGiB: gib) == nil)
    }
}

@Test func occupancyHandlesEmptyFullAndRoundedVolumes() throws {
    let capacity = try #require(DiskCapacity(totalGiB: 460.43))
    #expect(capacity.usage(availableGiB: 0)?.usedPercent == 100)
    #expect(ReadingText.diskPercent(try #require(capacity.usage(availableGiB: 0))) == "100%")
    #expect(ReadingText.diskPercent(try #require(capacity.usage(availableGiB: 1))) == ">99%")
    #expect(capacity.usage(availableGiB: 460.43)?.usedPercent == 0)
    let empty = try #require(DiskCapacity(totalGiB: 61.39)?.usage(availableGiB: 61.4))
    #expect(empty.usedGiB == 0)
    let mac = try #require(capacity.usage(availableGiB: 12))
    #expect(ReadingText.percent(mac.usedPercent) == "97%")
    #expect(ReadingText.used(mac) == "448,4 de 460,4 GiB usados")
    let large = try #require(DiskCapacity(totalGiB: 2048)?.usage(availableGiB: 512))
    #expect(ReadingText.used(large) == "1,5 de 2 TiB usados")
    let reserve = try #require(DiskCapacity(totalGiB: 1830.21, reservedGiB: 75.43)?.usage(availableGiB: 1190.1))
    #expect(ReadingText.percent(reserve.usedPercent) == "31%")
    #expect(ReadingText.used(reserve) == "564,7 de 1830,2 GiB usados")
    #expect(ReadingText.disk(free: 1190.1, usage: reserve).contains("1190,1 GiB libres"))
}

@Test func diskDescribesEachWarningBesideItsReading() throws {
    let small = try #require(DiskCapacity(totalGiB: 61.41)?.usage(availableGiB: 17))
    #expect(
        ReadingText.disk(free: 17, usage: small)
            == "72% de uso (Atención), 44,4 de 61,4 GiB usados, 17 GiB libres (Nivel crítico)")
    let large = try #require(DiskCapacity(totalGiB: 1024)?.usage(availableGiB: 64))
    #expect(
        ReadingText.disk(free: 64, usage: large) == "94% de uso (Nivel crítico), 960 de 1024 GiB usados, 64 GiB libres")
    #expect(ReadingText.disk(free: 17, usage: nil) == "17 GiB libres (Nivel crítico)")
    #expect(ReadingText.disk(free: nil, usage: nil) == "— (Sin datos)")
}
