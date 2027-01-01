import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

private func sampleDisks() throws -> DiskInventory {
    let source = """
        {"volumes":[
          {"id":"8:2","disk":"sda","name":"/home","primary":true,
           "totalBytes":65938485412,"availableBytes":18253611008,"reservedBytes":0},
          {"id":"8:1","disk":"sda","name":"/","primary":false,
           "totalBytes":536870912000,"availableBytes":32212254720,"reservedBytes":0},
          {"id":"259:1","disk":"nvme0n1","name":"Proyectos","primary":false,
           "totalBytes":2199023255552,"availableBytes":1610612736000,"reservedBytes":0}],
         "unmounted":[{"disk":"sdb","totalBytes":128035676160}],"partial":false}
        """
    return try JSONDecoder().decode(DiskInventory.self, from: Data(source.utf8))
}

private actor DiskReader {
    private(set) var requests: [UUID] = []
    func read(_ id: UUID) throws -> DiskInventory {
        requests.append(id)
        return try sampleDisks()
    }
}

@MainActor private func finishDiskRead(_ monitor: DiskMonitor) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while monitor.state == .loading && .now < end { await Task.yield() }
    try #require(monitor.state == .ready(try sampleDisks()))
}

@Test @MainActor func diskReadsFollowOnlyTheExpandedLiveMachine() async throws {
    let reader = DiskReader()
    let snapshot = try fleetWithCPUs()
    let model = FleetModel(
        readDisks: { try await reader.read($0) }, readProcesses: { _ in throw CancellationError() }, load: { snapshot })
    defer { model.show(false) }
    await loadPanel(model)
    let id = try #require(model.selectedID)
    let legacy = try #require(snapshot.machines.last?.id)
    #expect(await reader.requests.isEmpty)
    model.showingDisks = true
    try await finishDiskRead(model.disks)
    model.disks.follow(id)
    #expect(await reader.requests == [id])
    model.refresh()
    // Keep the previous rows visible during a background refresh.
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while await reader.requests.count < 2 && .now < end { await Task.yield() }
    #expect(await reader.requests == [id, id])
    model.sleep(true)
    #expect(model.disks.state == .idle)
    model.sleep(false)
    model.selectedID = legacy
    #expect(!model.showingDisks)
    model.showingDisks = true
    #expect(model.disks.state == .idle)
    model.selectedID = id
    model.showingDisks = true
    model.tab = .processes
    #expect(!model.showingDisks && model.disks.state == .idle)
    model.tab = .summary
    model.showingDisks = true
    model.showingSettings = true
    #expect(!model.showingDisks && model.disks.state == .idle)
    model.showingSettings = false
    model.showingDisks = true
    model.show(false)
    #expect(!model.showingDisks && model.disks.state == .idle)
    #expect(await reader.requests == [id, id])
}

@Test @MainActor func diskMonitorRejectsLateResultsAndRetriesErrors() async throws {
    let previous = UUID()
    let current = UUID()
    let monitor = DiskMonitor { id in
        if id == previous {
            try? await Task.sleep(for: .seconds(2))
            throw CancellationError()
        }
        return try sampleDisks()
    }
    monitor.follow(previous)
    await Task.yield()
    monitor.follow(current)
    try await finishDiskRead(monitor)
    monitor.follow(nil)
    #expect(monitor.state == .idle)
    let failing = DiskMonitor { id in
        if id == previous { throw CancellationError() }
        return try sampleDisks()
    }
    failing.follow(previous)
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while failing.state == .loading && .now < end { await Task.yield() }
    #expect(failing.state == .failed)
    failing.follow(previous, force: true)
    #expect(failing.state == .loading)
    failing.follow(current)
    try await finishDiskRead(failing)
}

@Test @MainActor func renderDiskDisclosureAndVolumeRows() async throws {
    let data = try fleetWithCPUs(8)
    let model = FleetModel(readDisks: { _ in try sampleDisks() }, load: { data })
    defer { model.show(false) }
    await loadPanel(model)
    let machine = try #require(model.selected)
    let size = PanelLayout.size(count: 5, availableHeight: 950, networkCount: 5, fullPage: true)
    for scheme in [ColorScheme.light, .dark] {
        model.showingDisks = false
        let panel = Panel(model: model, size: size, setLogin: {}).background(.background)
        try await withOffscreenView(panel, scheme: scheme) { window, host in
            try saveView(host, name: "disks-closed-\(scheme)")
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: kind, location: NSPoint(x: 53, y: size.height - 354),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try #require(model.showingDisks)
            try await finishDiskRead(model.disks)
            try await Task.sleep(for: .milliseconds(130))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try saveView(host, name: "disks-panel-\(scheme)")
        }
        let section = DiskSection(
            monitor: model.disks, expanded: .constant(true), supported: true,
            free: 17, usage: nil, retry: {}, reveal: {}
        )
        .font(.system(size: 13, weight: .medium))
        .frame(width: 332).padding(15).background(Palette.surface)
        try await withOffscreenView(section, scheme: scheme) { _, host in
            #expect(host.bounds.width == 362)
            try saveView(host, name: "disks-\(scheme)")
        }
        let detail = MachineDetail(model: model, machine: machine, now: .now, cpuExpanded: true)
            .frame(width: 362).fixedSize(horizontal: false, vertical: true).background(Palette.surface)
        try await withOffscreenView(detail, scheme: scheme) { _, host in
            #expect(host.bounds.width == 362)
            try saveView(host, name: "processors-disks-\(scheme)")
        }
    }
}
