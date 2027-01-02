import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

private let tower = UUID(uuidString: "00000000-0000-4000-8000-000000000075")!
private let laptop = UUID(uuidString: "00000000-0000-4000-8000-000000000076")!

func fleetWithCPUs(_ count: Int = 10, supported: Bool = true, age: Int = 0, tick: Int = 0) throws
    -> FleetSnapshot
{
    let values = [98, 72, 0, 100, 54, 80, 14, 35, 91, 23, 71, 4, 88, 85, 1, 34]
    let readings = (0..<count).map { index -> Int in
        let current = values[index % values.count]
        if tick == 0 { return current }
        let phase = Double(index) * 1.7 + Double(tick) * 0.42
        let burst = max(0, sin(phase)) * 34
        let jitter = Double(abs(97 * index + 71 * tick * tick) % 21) - 10
        return min(100, max(0, Int(Double(current) * 0.66 + burst + jitter)))
    }
    let logical = readings.map(String.init).joined(separator: ",")
    let total = tick == 0 ? 54.7 : Double(readings.reduce(0, +)) / Double(count)
    let time = try Date.ISO8601FormatStyle().parse("2026-12-30T09:10:00Z")
        .addingTimeInterval(Double(tick * 5)).ISO8601Format()
    let json = """
        {"readAt":"\(time)","machines":[
          {"id":"\(tower)","name":"Build Server","os":"linux","status":"online","ageSeconds":\(age),
           "lastHeartbeatAt":"\(time)","processesSupported":\(supported),
           "cpu":{"cores":\(count),"logicalPercent":[\(logical)],"usedPercent":\(total),"load1m":3.44,"temperatureC":62},
           "memory":{"totalGiB":16,"availableGiB":4,"usedPercent":75},
           "disk":{"availableGiB":17,"totalGiB":61.41},"disksSupported":true,
           "network":{"rxBytesPerSecond":12300000,"txBytesPerSecond":845000,"latencyMs":9.2,"packetLossPercent":0,
             "speedTestSupported":true,
             "lastSpeedTest":{"downloadMbps":824.01,"uploadMbps":900.24,"measuredAt":"2026-12-29T10:07:59Z"}}},
          {"id":"\(laptop)","name":"Laptop","os":"darwin","status":"online","ageSeconds":0,
           "lastHeartbeatAt":"2026-12-30T09:10:00Z","processesSupported":true,"cpu":{"cores":10,"usedPercent":19}}
        ]}
        """
    return try FleetSnapshot.decode(Data(json.utf8))
}

private actor ProcessorFeed {
    private var tick = -36
    func next(count: Int) throws -> FleetSnapshot {
        defer { tick = min(tick + 1, 0) }
        return try fleetWithCPUs(count, tick: tick)
    }
}

@MainActor private func loadProcessorCharts(_ count: Int) async throws -> FleetModel {
    let feed = ProcessorFeed()
    let model = FleetModel(load: { try await feed.next(count: count) })
    await loadPanel(model)
    for _ in 1...36 {
        await withCheckedContinuation { ready in
            model.didChange = {
                model.didChange = nil
                ready.resume()
            }
            model.refresh()
        }
    }
    try #require(model.fleet.history[tower].count == 37)
    return model
}

@Test func processorHistoryPreservesIndicesAndTimeGaps() throws {
    var history = FleetHistory()
    for tick in [-8, -7, -7, -6, -1, 0] {
        history.record(try fleetWithCPUs(tick == -6 ? 4 : 10, tick: tick))
    }
    let samples = history[tower]
    try #require(samples.count == 5)
    #expect(samples.last?.logicalPercent?.count == 10)
    #expect(samples.last?[processor: 0, count: 10] == 98)
    #expect(samples.last?[processor: 2, count: 10] == 0)
    #expect(samples.last?[processor: 10, count: 10] == nil)
    #expect(samples[2][processor: 0, count: 10] == nil)
    #expect(history[laptop].allSatisfy { $0.logicalPercent == nil })
    let axis = try #require(TrendAxis(samples))
    #expect(axis.nearest(to: 0) == samples.first)
    #expect(axis.nearest(to: 0.13) == samples[1])
    #expect(axis.nearest(to: 0.56) == nil)
    #expect(axis.nearest(to: 1) == samples.last)
    #expect(axis.fraction(at: samples[3].time) == 0.875)
    let initial = try #require(TrendAxis(Array(samples.suffix(2))))
    #expect(initial.nearest(to: 0) == nil)
    #expect(initial.nearest(to: 0.83) == samples[3])
    #expect(TrendAxis([]) == nil)
}

private func sampleProcesses(_ id: UUID) throws -> ProcessSnapshot {
    let names = [
        "swift-frontend", "clang", "rustc", "buildkitd", "node",
        "python3", "postgres", "dockerd", "redis-server", "java",
    ]
    let rows = names.enumerated().map { index, name in
        let cpu = [225.8, 118.4, 55, 38.5, 27.1, 9.2, 4.1, 2.0, 0.02, 0][index]
        let token = ["buildkitd", "dockerd"].contains(name) ? "" : #","token":"example""#
        return """
            {"pid":\(1401 + index),"name":"\(name)","cpuPercent":\(cpu),"rssBytes":\((index + 1) * 157_286_400)\(token)}
            """
    }
    let json = """
        {"machineId":"\(id)","sampledAt":"2026-12-30T09:10:00Z",
         "byCpu":[\(rows.joined(separator: ","))],"byMemory":[\(rows.reversed().joined(separator: ","))]}
        """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(ProcessSnapshot.self, from: Data(json.utf8))
}

@MainActor func loadPanel(_ model: FleetModel) async {
    await withCheckedContinuation { ready in
        model.didChange = {
            model.didChange = nil
            ready.resume()
        }
        model.show(true)
    }
    model.selectedID = tower
}

@MainActor private func finishRead(_ monitor: ProcessMonitor) async {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while monitor.state == .loading && .now < end { await Task.yield() }
    #expect(monitor.state != .loading)
}

private actor Recorder {
    var requests: [UUID] = []
    func read(_ id: UUID) throws -> ProcessSnapshot {
        requests.append(id)
        return try sampleProcesses(id)
    }
}

@Test @MainActor func onlyTheVisibleProcessTabRequestsProcesses() async throws {
    let calls = Recorder()
    let model = FleetModel(readProcesses: { try await calls.read($0) }, load: { try fleetWithCPUs() })
    defer { model.show(false) }
    await loadPanel(model)
    #expect(await calls.requests.isEmpty)
    model.tab = .processes
    await finishRead(model.processes)
    #expect(await calls.requests == [tower])
    #expect(model.processes.state == .ready(try sampleProcesses(tower)))
    model.processes.follow(tower)
    model.processes.togglePause()
    model.refresh()
    #expect(model.processes.paused)
    #expect(await calls.requests == [tower])
    model.processes.togglePause()
    model.selectedID = laptop
    #expect(model.tab == .summary)
    #expect(model.processes.state == .idle)
    model.tab = .processes
    await finishRead(model.processes)
    #expect(model.processes.state == .ready(try sampleProcesses(laptop)))
    model.sleep(true)
    #expect(model.processes.state == .idle)
    model.show(false)
    #expect(model.tab == .summary)
    #expect(model.selectedID == nil)
}

@Test @MainActor func staleOrUnsupportedMachinesNeverReceiveProcessCommands() async throws {
    for data in [try fleetWithCPUs(supported: false), try fleetWithCPUs(age: 16)] {
        let calls = Recorder()
        let model = FleetModel(readProcesses: { try await calls.read($0) }, load: { data })
        await loadPanel(model)
        model.tab = .processes
        await Task.yield()
        #expect(model.processes.state == .idle)
        #expect(await calls.requests.isEmpty)
        model.show(false)
    }
}

@Test @MainActor func processReadErrorsStayLocalAndRateLimitsSurviveManualRefresh() async throws {
    let recorder = Recorder()
    let model = FleetModel(
        readProcesses: { id in
            _ = try await recorder.read(id)
            throw AgentError.rateLimited
        },
        load: { try fleetWithCPUs() })
    defer { model.show(false) }
    await loadPanel(model)
    model.tab = .processes
    await finishRead(model.processes)
    #expect(model.processes.state == .failed(.rateLimited))
    #expect(model.fleet.error == nil)
    model.refresh()
    #expect(model.processes.state == .failed(.rateLimited))
    #expect(await recorder.requests == [tower])
    model.tab = .summary
    #expect(model.processes.state == .idle)
}

@Test @MainActor func mismatchedProcessSnapshotIsDiscarded() async throws {
    let monitor = ProcessMonitor(read: { _ in try sampleProcesses(laptop) })
    monitor.follow(tower)
    await finishRead(monitor)
    #expect(monitor.state == .failed(.invalidResponse))
}

@Test @MainActor func listSettingsSurviveRelaunchAndCanHideEveryMetric() throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = FleetModel(defaults: defaults)
    #expect(model.fields == RowMetric.standard)
    model.setFields([.cpu, .diskFree, .download, .lastTest])
    #expect(FleetModel(defaults: defaults).fields == model.fields)
    let machine = try #require(try fleetWithCPUs().machines.first)
    let row = MachineRow(
        machine: machine, name: "Equipo", condition: .live, sample: Sample(machine),
        history: [], favorite: false, fields: model.fields, open: {})
    #expect(row.readingDescription.contains("CPU 55%"))
    #expect(row.readingDescription.contains("17 GiB libres"))
    #expect(row.readingDescription.contains("824 Mbps"))
    #expect(!row.readingDescription.contains("RAM"))
    #expect(!row.readingDescription.contains("Ping"))
    #expect(!row.readingDescription.contains("en uso"))
    model.setFields([])
    #expect(FleetModel(defaults: defaults).fields.isEmpty)
    #expect(PanelLayout.rowHeight(fields: [], network: true) == 39)
    #expect(PanelLayout.rowHeight(fields: [.ram], network: true) == 61)
    #expect(PanelLayout.rowHeight(fields: [.diskFree, .temperature], network: false) == 61)
    #expect(PanelLayout.rowHeight(fields: [.ping, .upload], network: true) == 61)
    #expect(PanelLayout.rowHeight(fields: [.ping], network: false) == 39)
    model.setFields(RowMetric.standard)
    #expect(FleetModel(defaults: defaults).fields == RowMetric.standard)
}

// AppKit has a single mouse. Tests run in parallel, so each window that
// receives events waits for its turn.
@MainActor private enum Mouse {
    static var taken = false
    static var waiting: [CheckedContinuation<Void, Never>] = []

    static func take() async {
        if taken { await withCheckedContinuation { waiting.append($0) } }
        taken = true
    }

    static func release() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}

@MainActor
func withOffscreenView<Content: View>(
    _ view: Content, scheme: ColorScheme,
    action: @MainActor (NSWindow, NSView) async throws -> Void
) async throws {
    await Mouse.take()
    defer { Mouse.release() }
    let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: host.fittingSize),
        styleMask: .borderless, backing: .buffered, defer: false)
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
    window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
    window.isExcludedFromWindowsMenu = true
    window.ignoresMouseEvents = true
    window.contentView = host
    window.orderBack(nil)
    defer {
        window.orderOut(nil)
        window.contentView = nil
    }
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    try await action(window, host)
}

@MainActor func saveView(_ host: NSView, name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] else { return }
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    let url = URL(fileURLWithPath: dir).appending(path: "\(name).png")
    try image.representation(using: .png, properties: [:])?.write(to: url)
}

@Test @MainActor func renderCPUProcessesAndSettings() async throws {
    let data = try fleetWithCPUs()
    let model = FleetModel(readProcesses: { try sampleProcesses($0) }, load: { data })
    defer { model.show(false) }
    await loadPanel(model)
    let size = PanelLayout.size(count: 5, availableHeight: 900, networkCount: 5)
    for scheme in [ColorScheme.light, .dark] {
        model.selectedID = tower
        model.tab = .processes
        await finishRead(model.processes)
        let panel = Panel(model: model, size: size, setLogin: {}).background(.background)
        try await withOffscreenView(panel, scheme: scheme) { _, host in
            #expect(host.bounds.size == size)
            try saveView(host, name: "processes-\(scheme)")
        }
        model.selectedID = nil
        model.showingSettings = true
        try await withOffscreenView(panel, scheme: scheme) { _, host in
            #expect(host.bounds.size == size)
            try saveView(host, name: "settings-\(scheme)")
        }
        model.showingSettings = false
    }
}

@Test(arguments: [4, 6, 8, 10, 16])
@MainActor func renderLogicalProcessorCharts(_ count: Int) async throws {
    let model = try await loadProcessorCharts(count)
    defer { model.show(false) }
    let machine = try #require(model.selected)
    let history = model.fleet.history[tower]
    let values = try #require(history.last?.logicalPercent)
    try #require(values.count == count)
    for scheme in [ColorScheme.light, .dark] {
        let detail = MachineDetail(model: model, machine: machine, now: .now, cpuExpanded: true)
            .frame(width: 362).fixedSize(horizontal: false, vertical: true).background(Palette.surface)
        try await withOffscreenView(detail, scheme: scheme) { _, host in
            #expect(host.bounds.width == 362)
            try saveView(host, name: "processors-\(count)-\(scheme)")
        }
        let cursor = LogicalCPUs(values: values, history: history, pointer: .init(index: 3, time: history[18].time))
            .padding(.top, 20).padding(.bottom, 8).frame(width: 332).background(Palette.surface)
        try await withOffscreenView(cursor, scheme: scheme) { _, host in
            #expect(host.bounds.width == 332)
            let columns = LogicalCPUs.columns(for: count)
            let rows = count / columns
            let gap = CGFloat(columns >= 7 ? 4 : 6)
            let side = (host.bounds.width + gap) / CGFloat(columns) - gap
            let gridHeight = host.bounds.height - 28
            #expect(rows <= 2 && count == columns * rows)
            #expect(abs(gridHeight - (CGFloat(rows) * (side + gap) - gap)) < 1)
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / host.bounds.width
            // Each square has a trace below its number, not just a latest-value dot.
            for index in values.indices {
                let left = CGFloat(index % columns) * (side + gap)
                let top = 20 + CGFloat(index / columns) * (side + gap)
                let xs = Int((left + 4) * scale)..<Int((left + side - 4) * scale)
                let ys = Int((top + (columns >= 7 ? 15 : 19)) * scale)..<Int((top + side - 1) * scale)
                let ink = xs.filter { x in
                    ys.contains { y in
                        let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                        return (color?.saturationComponent ?? 0) > 0.24
                    }
                }
                #expect(ink.count > xs.count / 2, "Processor \(index + 1) should have a history trace")
            }
            try saveView(host, name: "cursor-\(count)-\(scheme)")
        }
    }
}

@Test @MainActor func checkPanelActions() async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let snapshot = try fleetWithCPUs(16)
    let model = FleetModel(
        defaults: defaults, readProcesses: { try sampleProcesses($0) },
        speedTest: { _ in
            Issue.record("Unexpected speed test")
            throw AgentError.unavailable
        },
        load: { snapshot })
    defer { model.show(false) }
    await loadPanel(model)
    let size = PanelLayout.size(count: 5, availableHeight: 950, networkCount: 5)
    let panel = Panel(model: model, size: size, setLogin: {}).background(.background)
    try await withOffscreenView(panel, scheme: .dark) { window, host in
        // Interactions are confined to this fixture, never the active application.
        @MainActor func press(_ x: CGFloat, _ top: CGFloat) async throws {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: kind, location: NSPoint(x: x, y: size.height - top),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        @MainActor func showsCriticalCore() throws -> Bool {
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = image.pixelsWide / Int(host.bounds.width)
            return hasRedInk(image, (25 * scale)..<(66 * scale), (178 * scale)..<(216 * scale))
        }
        #expect(try !showsCriticalCore())
        try await press(43, 119)
        #expect(try showsCriticalCore())
        try saveView(host, name: "panel-open")
        try await press(43, 119)
        #expect(try !showsCriticalCore())
        #expect(model.processes.state == .idle)
        try await press(171, 24)
        try #require(model.tab == .processes)
        await finishRead(model.processes)
        #expect(model.processes.state == .ready(try sampleProcesses(tower)))
        try await press(323, 158)
        try saveView(host, name: "processes-memory")
        try await press(319, 125)
        #expect(model.processes.paused)
        try await press(84, 24)
        #expect(model.tab == .summary)
        #expect(model.processes.state == .idle)
        try await press(24, 24)
        #expect(model.selected == nil)
        try saveView(host, name: "panel-list")
        try await press(259, 24)
        #expect(model.showingSettings)
        #expect(model.fields == RowMetric.standard)
        try await press(35, 101)
        #expect(!model.fields.contains(.cpu))
        try await press(35, 367)
        #expect(model.fields.contains(.lastTest))
        #expect(FleetModel(defaults: defaults).fields == model.fields)
        try saveView(host, name: "settings-custom")
        try await press(314, 592)
        #expect(model.fields == RowMetric.standard)
        try await press(24, 24)
        #expect(!model.showingSettings)
    }
}
