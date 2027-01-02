import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

private func snapshot(cpu: Double = 94, ram: Double = 75, offset: Int = 0, free: Double = 11.9) throws -> FleetSnapshot
{
    let time = Date(timeIntervalSince1970: 1_767_225_600 + Double(offset)).ISO8601Format()
    let json = """
        {"readAt":"\(time)","machines":[
          {"id":"00000000-0000-4000-8000-000000000001","name":"Studio Mac","os":"darwin",
           "status":"online","lastHeartbeatAt":"\(time)","ageSeconds":0,
           "cpu":{"cores":10,"load1m":7,"usedPercent":\(cpu),"temperatureC":113},
           "memory":{"totalGiB":16,"availableGiB":4,"usedPercent":\(ram)},"disk":{"availableGiB":\(free)}}
        ]}
        """
    return try FleetSnapshot.decode(Data(json.utf8))
}

@Test @MainActor func localNamesAndCPUChoiceStayOnTheMac() throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let machine = try #require(try snapshot().machines.first)
    let model = FleetModel(defaults: defaults)
    model.rename(machine, to: "   Laptop  ")
    #expect(model.name(for: machine) == "Laptop")
    #expect(machine.name == "Studio Mac")
    model.toggleFavorite(machine)
    let restarted = FleetModel(defaults: defaults)
    #expect(restarted.name(for: machine) == "Laptop")
    #expect(restarted.favoriteID == machine.id)
    restarted.rename(machine, to: "  ")
    restarted.toggleFavorite(machine)
    #expect(restarted.name(for: machine) == machine.name)
    #expect(restarted.favoriteID == nil)
}

@Test @MainActor func menuRespectsShortScreensAndLargeFleets() {
    let compact = PanelLayout.size(count: 12, availableHeight: 600)
    #expect(compact.height <= 600)
    let desktop = PanelLayout.size(count: 100, availableHeight: 1080)
    #expect(desktop.height == PanelLayout.header + 8 * PanelLayout.row + PanelLayout.footer)
}

@Test @MainActor func renderHighLoadRow() throws {
    var history = FleetHistory()
    for (i, cpu) in [84.0, 78, 82, 86, 93, 75, 96, 93, 82, 88, 98, 94].enumerated() {
        history.record(try snapshot(cpu: cpu, offset: i * 5))
    }
    let machine = try #require(try snapshot().machines.first)
    for scheme in [ColorScheme.light, .dark] {
        let row = MachineRow(
            machine: machine, name: machine.name, condition: .live,
            sample: Sample(machine, capacity: DiskCapacity(totalGiB: 460.43)),
            history: history[machine.id], favorite: false, open: {}
        )
        .frame(width: PanelLayout.width - 20)
        .background(Palette.surface)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 724)
        #expect(image.height == 166)
        let pixels = NSBitmapImageRep(cgImage: image)
        #expect(hasRedInk(pixels, 520..<670, 10..<58), "CPU sparkline")
        #expect(hasRedInk(pixels, 130..<242, 80..<95), "CPU meter")
        #expect(hasRedInk(pixels, 300..<360, 65..<105), "94% value")
        #expect(hasRedInk(pixels, 335..<465, 110..<150), "97% disk usage")
        #expect(hasRedInk(pixels, 490..<630, 110..<150), "11.9 GiB free")
        if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
            let url = URL(fileURLWithPath: directory).appending(path: "high-load-\(scheme).png")
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

@Test(arguments: [17.0, 64.0])
@MainActor func diskRowSeparatesUsageAndAvailableSpace(_ free: Double) throws {
    let machine = try #require(try snapshot(free: free).machines.first)
    let capacity = try #require(DiskCapacity(totalGiB: free == 17 ? 61.41 : 1024))
    let sample = try #require(Sample(machine, capacity: capacity))
    for scheme in [ColorScheme.light, .dark] {
        let row = MachineRow(
            machine: machine, name: "Equipo", condition: .live, sample: sample,
            history: [], favorite: false, open: {}
        )
        .frame(width: PanelLayout.width - 20)
        .background(Palette.surface)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        #expect(hasYellowInk(pixels, 335..<465, 110..<150) == (free == 17), "72% in yellow")
        #expect(hasRedInk(pixels, 335..<465, 110..<150) == (free == 64), "only critical usage is red")
        #expect(hasRedInk(pixels, 545..<655, 110..<150) == (free == 17), "free space")
        #expect(hasRedInk(pixels, 670..<700, 110..<150) == (free == 17), "low space warning triangle")
        if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
            let url = URL(fileURLWithPath: directory).appending(path: "disk-row-\(Int(free))-\(scheme).png")
            try pixels.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

@Test(arguments: [11.9, 17.0, 64.0, 1190.1])
@MainActor func renderDiskInMachineDetail(_ free: Double) async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let machine = try #require(try snapshot(free: free).machines.first)
    let total =
        switch free {
        case 17: 61.41
        case 64: 1024.0
        case 1190.1: 1830.21
        default: 460.43
        }
    let reserve = free > 1000 ? 75.43 : 0
    defaults.set(
        [
            machine.id.uuidString: ["totalGiB": total, "reservedGiB": reserve],
            "invalid": ["totalGiB": 0.0],
        ], forKey: "diskVolumes")
    let model = FleetModel(defaults: defaults, load: { try snapshot(free: free) })
    defer { model.show(false) }
    await withCheckedContinuation { continuation in
        model.didChange = {
            model.didChange = nil
            continuation.resume()
        }
        model.show(true)
    }
    let sample = try #require(model.fleet.sample(for: machine, at: .now))
    let usage = try #require(sample.diskUsage)
    #expect(usage.capacity.totalGiB == total)
    #expect(usage.capacity.reservedGiB == reserve)
    for scheme in [ColorScheme.light, .dark] {
        let detail = MachineDetail(model: model, machine: machine, now: .now)
            .frame(width: PanelLayout.width - 20, height: PanelLayout.row * 5)
            .background(Palette.surface)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: detail)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        #expect(image.width == 724 && image.height == 830)
        let criticalUsage = free == 11.9 || free == 64
        #expect(hasRedInk(pixels, 40..<285, 730..<780) == criticalUsage, "disk bar")
        #expect(hasRedInk(pixels, 605..<695, 700..<744) == criticalUsage, "disk percent")
        if free == 17 {
            #expect(hasYellowInk(pixels, 40..<285, 730..<780), "72% bar")
            #expect(hasYellowInk(pixels, 605..<695, 700..<744), "72% value")
        }
        #expect(hasRedInk(pixels, 535..<690, 776..<818) == (free <= 20), "available space")
        // The used/total text must remain legible even when the disk is red.
        let captionY = reserve > 0 ? 744..<770 : 785..<806
        let hasLabel = (30..<340).contains { x in
            captionY.contains { y in
                guard let ink = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return ink.saturationComponent < 0.1
                    && (scheme == .dark ? ink.brightnessComponent > 0.8 : ink.brightnessComponent < 0.25)
            }
        }
        #expect(hasLabel, "used capacity stays in the primary text color")
        if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
            let url = URL(fileURLWithPath: directory).appending(path: "machine-\(Int(free))-\(scheme).png")
            try pixels.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

// Check each region independently, excluding neutral text and antialiased edges.
func hasRedInk(_ pixels: NSBitmapImageRep, _ xRange: Range<Int>, _ yRange: Range<Int>) -> Bool {
    hasInk(pixels, xRange, yRange) { $0 < 0.035 || $0 > 0.96 }
}

private func hasYellowInk(_ pixels: NSBitmapImageRep, _ xRange: Range<Int>, _ yRange: Range<Int>) -> Bool {
    hasInk(pixels, xRange, yRange) { (0.095...0.15).contains($0) }
}

private func hasInk(
    _ pixels: NSBitmapImageRep, _ xRange: Range<Int>, _ yRange: Range<Int>, hueMatches: (CGFloat) -> Bool
) -> Bool {
    var matches = 0
    for x in xRange {
        for y in yRange {
            guard let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if c.saturationComponent > 0.38 && hueMatches(c.hueComponent) {
                matches += 1
            }
            if matches > 50 { return true }
        }
    }
    return false
}

@Test(arguments: [12.0, 17.0, 20.0, 20.1, 80.0])
@MainActor func diskColorInListAndDetail(_ gib: Double) throws {
    for scheme in [ColorScheme.light, .dark] {
        for detail in [false, true] {
            let disk = DiskReading(gib: gib, detailed: detail)
                .font(.system(size: detail ? 13 : 12, weight: .medium))
                .frame(width: detail ? 332 : 148, height: 24)
                .background(Palette.surface)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: disk)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let pixels = NSBitmapImageRep(cgImage: image)
            #expect(hasRedInk(pixels, (image.width - 210)..<(image.width - 42), 0..<image.height) == (gib <= 20))
            if gib == 17, let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
                let file = "disk-\(detail ? "detail" : "list")-\(scheme).png"
                let url = URL(fileURLWithPath: directory).appending(path: file)
                try pixels.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
    }
}

@Test @MainActor func earlierPeakStaysRedAfterRecovery() throws {
    var history = FleetHistory()
    for (i, cpu) in [12.0, 20, 72, 81, 94, 97, 92, 83, 55, 35, 18, 15].enumerated() {
        history.record(try snapshot(cpu: cpu, offset: i * 5))
    }
    let id = try #require(try snapshot().machines.first?.id)
    let plot = Trend(samples: history[id], value: \.cpu, color: Palette.cpu)
        .frame(width: 320, height: 55).background(Palette.surface)
        .environment(\.colorScheme, .dark)
    let renderer = ImageRenderer(content: plot)
    renderer.scale = 2
    let image = try #require(renderer.cgImage)
    let pixels = NSBitmapImageRep(cgImage: image)
    let peak = try #require(pixels.colorAt(x: 291, y: 9)?.usingColorSpace(.sRGB))
    let recovery = try #require(pixels.colorAt(x: 633, y: 89)?.usingColorSpace(.sRGB))
    #expect(peak.redComponent > 0.6 && peak.redComponent > peak.blueComponent * 1.5)
    #expect(recovery.blueComponent > 0.6 && recovery.blueComponent > recovery.redComponent * 1.5)
    if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
        let url = URL(fileURLWithPath: directory).appending(path: "recovery.png")
        try pixels.representation(using: .png, properties: [:])?.write(to: url)
    }
}

@Test @MainActor func monitorClosesAndRecoversFromErrors() async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }

    actor Feed {
        var count = 0
        func next() throws -> FleetSnapshot {
            count += 1
            if count == 2 { throw AgentError.network }
            return try snapshot(offset: count * 5)
        }
    }
    let feed = Feed()
    let model = FleetModel(defaults: defaults, load: { try await feed.next() })
    func waitForRefresh(_ start: () -> Void) async {
        await withCheckedContinuation { continuation in
            model.didChange = {
                model.didChange = nil
                continuation.resume()
            }
            start()
        }
    }
    await waitForRefresh { model.show(true) }
    let machine = try #require(model.machines.first)
    model.selectedID = machine.id
    model.keepOpen = true
    #expect(model.fleet.onlineCount(at: .now) == 1)
    await waitForRefresh { model.refresh() }
    #expect(model.fleet.error == .network)
    #expect(model.fleet.sample(for: machine, at: .now) == nil)
    model.sleep(true)
    await waitForRefresh { model.sleep(false) }
    #expect(model.fleet.sample(for: machine, at: .now)?.cpu == 94)
    #expect(model.fleet.history[machine.id].count == 2)
    model.show(false)
    #expect(!model.keepOpen)
    #expect(model.selectedID == nil)
    model.refresh()
    await Task.yield()
    #expect(await feed.count == 3)
}

@Test(arguments: [false, true])
@MainActor func oldReadingsStayVisibleWithoutLookingLikeAnAlert(_ refreshing: Bool) throws {
    let machine = try #require(try snapshot().machines.first)
    let row = MachineRow(
        machine: machine, name: machine.name, condition: .stale,
        sample: Sample(machine, capacity: DiskCapacity(totalGiB: 460.43)),
        history: [], favorite: false, refreshing: refreshing, open: {}
    )
    .frame(width: PanelLayout.width - 20)
    .background(Palette.surface)
    .environment(\.colorScheme, .dark)
    let renderer = ImageRenderer(content: row)
    renderer.scale = 2
    let pixels = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    let mark = (22..<48).flatMap { x in (15..<55).compactMap { pixels.colorAt(x: x, y: $0)?.usingColorSpace(.sRGB) } }
    #expect(mark.contains { $0.brightnessComponent > 0.4 }, "visible mark")
    #expect(!mark.contains { $0.saturationComponent > 0.38 }, "neutral color")
    #expect(hasRedInk(pixels, 300..<360, 65..<105), "94% value")
    #expect(hasRedInk(pixels, 335..<465, 110..<150), "97% disk usage")
    if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
        let url = URL(fileURLWithPath: directory).appending(path: "old-readings-\(refreshing).png")
        try pixels.representation(using: .png, properties: [:])?.write(to: url)
    }
}
