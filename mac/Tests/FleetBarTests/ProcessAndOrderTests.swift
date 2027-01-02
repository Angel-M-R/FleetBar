import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

private let ids = (1...4).map { UUID(uuidString: "00000000-0000-4000-8000-00000000000\($0)")! }

private func fleet(_ names: [String]) throws -> FleetSnapshot {
    let time = Date().ISO8601Format()
    let machines = names.enumerated().map { index, name in
        """
        {"id":"\(ids[index])","name":"\(name)","os":"linux","status":"online","lastHeartbeatAt":"\(time)",
         "ageSeconds":0,"cpu":{"cores":4,"load1m":1,"usedPercent":20,"temperatureC":50},
         "memory":{"totalGiB":16,"availableGiB":4,"usedPercent":75},"disk":{"availableGiB":90},
         "processesSupported":true}
        """
    }
    return try FleetSnapshot.decode(
        Data("{\"readAt\":\"\(time)\",\"machines\":[\(machines.joined(separator: ","))]}".utf8))
}

private func processes(asked: Bool = false) throws -> ProcessSnapshot {
    let own =
        #"{"pid":42,"name":"Build Worker","cpuPercent":180,"rssBytes":900000000,"token":"abc","endRequested":\#(asked)}"#
    let system = #"{"pid":9,"name":"kernel_task","cpuPercent":12,"rssBytes":700000000}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(
        ProcessSnapshot.self,
        from: Data(
            "{\"machineId\":\"\(ids[0])\",\"sampledAt\":\"\(Date().ISO8601Format())\",\"byCpu\":[\(own),\(system)],\"byMemory\":[\(own),\(system)]}"
                .utf8))
}

@MainActor private func first(_ monitor: ProcessMonitor) -> ProcessReading? {
    if case .ready(let snapshot) = monitor.state { snapshot.byCpu.first } else { nil }
}

private actor Requests {
    private(set) var forced: [Bool] = []
    func add(_ process: ProcessReading) { forced.append(process.endRequested) }
}

@MainActor private func loaded(_ model: FleetModel) async {
    await withCheckedContinuation { done in
        model.didChange = {
            model.didChange = nil
            done.resume()
        }
        model.show(true)
    }
}

@MainActor private func wait(_ condition: () async -> Bool) async throws {
    for _ in 0..<100 where await !condition() { try await Task.sleep(for: .milliseconds(20)) }
    #expect(await condition())
}

@MainActor private func mouse(_ window: NSWindow, _ kind: NSEvent.EventType, x: CGFloat, top: CGFloat) throws {
    let height = try #require(window.contentView).bounds.height
    window.sendEvent(
        try #require(
            NSEvent.mouseEvent(
                with: kind, location: NSPoint(x: x, y: height - top), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)))
}

@Test @MainActor func chosenOrderIsSavedAndNewMachinesFollowByName() async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = FleetModel(defaults: defaults, load: { try fleet(["Delta", "Bravo"]) })
    await loaded(model)
    #expect(model.machines.map(\.name) == ["Bravo", "Delta"])
    model.move(ids[1], by: -1)
    model.move(ids[3], by: 1)
    #expect(model.machines.map(\.name) == ["Bravo", "Delta"])
    model.move(ids[1], by: 1)
    #expect(model.machines.map(\.name) == ["Delta", "Bravo"])
    model.show(false)

    let later = FleetModel(defaults: defaults, load: { try fleet(["Delta", "Bravo", "Charlie", "Alpha"]) })
    await loaded(later)
    #expect(later.machines.map(\.name) == ["Delta", "Bravo", "Alpha", "Charlie"])
    later.show(false)
}

@Test @MainActor func draggingARowReordersWithoutOpeningIt() async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let model = FleetModel(defaults: defaults, load: { try fleet(["Alpha", "Bravo", "Charlie"]) })
    await loaded(model)
    defer { model.show(false) }
    let size = PanelLayout.size(count: 3, availableHeight: 900)
    let row = PanelLayout.rowHeight(fields: model.fields, network: false)
    let first = PanelLayout.header + row / 2
    try await withOffscreenView(Panel(model: model, size: size, setLogin: {}), scheme: .light) { window, host in
        try mouse(window, .leftMouseDown, x: 190, top: first)
        for step in 1...17 {
            try mouse(window, .leftMouseDragged, x: 190, top: first + CGFloat(step) * row / 10)
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(model.machines.map(\.name) == ["Bravo", "Charlie", "Alpha"])
        try saveView(host, name: "reorder")
        try mouse(window, .leftMouseUp, x: 190, top: first + 1.7 * row)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.selectedID == nil)
        // And back up by a single place.
        try mouse(window, .leftMouseDown, x: 190, top: first + 2 * row)
        for step in 1...8 {
            try mouse(window, .leftMouseDragged, x: 190, top: first + 2 * row - CGFloat(step) * row / 10)
            try await Task.sleep(for: .milliseconds(15))
        }
        try mouse(window, .leftMouseUp, x: 190, top: first + 1.2 * row)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.machines.map(\.name) == ["Bravo", "Alpha", "Charlie"])
        #expect(model.selectedID == nil)
        // A click still opens the machine.
        try mouse(window, .leftMouseDown, x: 190, top: first)
        try mouse(window, .leftMouseUp, x: 190, top: first)
        try await wait { model.selectedID == ids[1] }
    }
}

@Test @MainActor func endingAProcessNeedsConfirmation() async throws {
    let requests = Requests()
    let monitor = ProcessMonitor(
        read: { _ in try processes(asked: await !requests.forced.isEmpty) },
        end: { _, process in await requests.add(process) })
    monitor.follow(ids[0])
    let machine = try #require(try fleet(["Alpha"]).machines.first)
    let view = ProcessesView(monitor: monitor, machine: machine)
        .padding(.horizontal, 17).frame(width: PanelLayout.width - 20, height: 430).background(Palette.surface)
    for scheme in [ColorScheme.light, .dark] {
        try await withOffscreenView(view, scheme: scheme) { window, host in
            try await wait { first(monitor) != nil }
            let before = await requests.forced.count
            let notice: CGFloat = before == 0 ? 0 : 28
            try await Task.sleep(for: .milliseconds(60))
            try saveView(host, name: "processes-\(scheme)")
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                try mouse(window, kind, x: PanelLayout.width - 20 - 26, top: 88 + notice)
            }
            try await wait { monitor.confirming?.pid == 42 }
            try await Task.sleep(for: .milliseconds(60))
            try saveView(host, name: "confirm-\(scheme)")
            #expect(await requests.forced.count == before)
            monitor.ask(toEnd: nil)
            await monitor.confirm()
            #expect(await requests.forced.count == before)
            monitor.ask(toEnd: first(monitor))
            await monitor.confirm()
            #expect(monitor.confirming == nil && monitor.notice != nil)
            try await wait { first(monitor)?.endRequested == true }
        }
    }
    // The second request forces the process that did not quit.
    #expect(await requests.forced == [false, true])

    monitor.ask(toEnd: try processes().byCpu[1])
    #expect(monitor.confirming == nil)
    monitor.ask(toEnd: try processes().byCpu[0])
    monitor.follow(ids[1])
    #expect(monitor.confirming == nil && monitor.notice == nil)
    monitor.follow(nil)
}

@Test @MainActor func aLateAnswerNeverTouchesANewVisit() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let monitor = ProcessMonitor(
        read: { _ in try processes() },
        end: { _, _ in for await _ in gate { break } })
    monitor.follow(ids[0])
    try await wait { first(monitor) != nil }
    monitor.ask(toEnd: first(monitor))
    let answer = Task { await monitor.confirm() }
    try await wait { monitor.ending }
    monitor.follow(nil)
    monitor.follow(ids[0])
    try await wait { first(monitor) != nil }
    monitor.ask(toEnd: first(monitor))
    open.yield()
    await answer.value
    #expect(monitor.confirming?.pid == 42 && monitor.notice == nil && !monitor.ending)
    monitor.follow(nil)
}

@Test @MainActor func theStaleListAcceptsNothingUntilItIsReadAgain() async throws {
    let requests = Requests()
    let monitor = ProcessMonitor(
        read: { _ in try processes(asked: await !requests.forced.isEmpty) },
        end: { _, process in await requests.add(process) })
    monitor.follow(ids[0])
    try await wait { first(monitor) != nil }
    let stale = first(monitor)
    monitor.ask(toEnd: stale)
    let answer = Task { await monitor.confirm() }
    try await wait { monitor.notice != nil }
    monitor.ask(toEnd: stale)
    #expect(monitor.confirming == nil)
    await answer.value
    #expect(first(monitor)?.endRequested == true && !monitor.ending)
    #expect(await requests.forced == [false])
    monitor.follow(nil)
}
