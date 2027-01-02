import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

private let machineID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
private let previous =
    #"{"downloadMbps":942.12,"uploadMbps":917.73,"measuredAt":"2026-12-27T07:25:00.212Z","transfer":{"bytes":1073741824,"durationMs":9500}}"#

private func networkSnapshot(
    index: Int = 0, running: Bool = false, supported: Bool = true, loss: Double = 0, cooldown: Int = 0,
    last: String = previous
) throws -> FleetSnapshot {
    let time = Date(timeIntervalSince1970: 1_798_365_600 + Double(index * 5)).ISO8601Format()
    let down = [1_000_000, 20_010_000, 7_300_000, 2_045_000, 3_055_000, 4_370_300, 8_110_000, 12_437_000]
    let up = [1_240_000, 2_010_000, 1_910_000, 1_580_100, 3_002_000, 720_000, 1_761_000, 840_000]
    let json = """
        {"readAt":"\(time)","machines":[
          {"id":"\(machineID.uuidString)","name":"Studio Mac","os":"darwin",
           "status":"online","lastHeartbeatAt":"\(time)","ageSeconds":0,
           "cpu":{"cores":10,"load1m":1.5,"usedPercent":\(35+index*2),"temperatureC":62},
           "memory":{"totalGiB":16,"availableGiB":4,"usedPercent":75},
           "disk":{"availableGiB":17,"totalGiB":61.41},
           "network":{"rxBytesPerSecond":\(down[index%down.count]),"txBytesPerSecond":\(up[index%up.count]),
            "latencyMs":\(loss==100 ? "null":"8.2"),"packetLossPercent":\(loss),
            "probedAt":"\(time)","speedTestSupported":\(supported),"speedTestRunning":\(running),
            "speedTestCooldownSeconds":\(cooldown),"lastSpeedTest":\(last)}}
        ]}
        """
    return try FleetSnapshot.decode(Data(json.utf8))
}

@MainActor private func receive(_ model: FleetModel, start: () -> Void) async {
    await withCheckedContinuation { continuation in
        model.didChange = {
            model.didChange = nil
            continuation.resume()
        }
        start()
    }
}

private actor TestService {
    var calls: [UUID] = []
    var tick = 0
    var fail = false

    func next() throws -> FleetSnapshot {
        defer { tick += 1 }
        return try networkSnapshot(index: tick)
    }

    func measure(_ machine: UUID) throws -> SpeedTestResult {
        calls.append(machine)
        if fail { throw AgentError.forbidden }
        return try SpeedTestResult.decode(
            Data(
                """
                {"measuredAt":"2026-12-27T09:00:00Z","downloadMbps":132.1,"uploadMbps":40.4}
                """.utf8))
    }

    func reject() { fail = true }
}

@Test @MainActor func onePressOnTheSelectedLiveMachineStartsASingleSustainedTest() async throws {
    let service = TestService()
    let model = FleetModel(speedTest: { try await service.measure($0) }, load: { try await service.next() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    await model.runSpeedTest(for: machineID)
    model.selectedID = machineID
    await receive(model) { model.refresh() }
    await model.runSpeedTest(for: UUID())
    #expect(await service.calls.isEmpty)
    await model.runSpeedTest(for: machineID)
    await model.runSpeedTest(for: machineID)
    await receive(model) { model.refresh() }
    #expect(await service.calls == [machineID])
    let state = try #require(model.tests[machineID])
    #expect(state.phase == .idle)
    #expect(state.remaining(at: .now) > 0)
    #expect(state.latest(model.selected?.network?.lastSpeedTest)?.downloadMbps == 132.1)
    let olderHeartbeat = try #require(try networkSnapshot(running: true).machines[0].network)
    #expect(state.displayPhase(for: olderHeartbeat, at: .now) == .idle)
    #expect(state.remaining(at: Date.now.addingTimeInterval(61)) == 0)
}

@Test @MainActor func pressingMeasureStartsImmediatelyWithoutASecondAction() async throws {
    await Mouse.take()
    defer { Mouse.release() }
    let service = TestService()
    let model = FleetModel(speedTest: { try await service.measure($0) }, load: { try await service.next() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    let machine = try #require(model.selected)
    let network = try #require(machine.network)
    let detail = NetworkDetail(model: model, machine: machine, network: network, history: [], now: .now)
    let host = NSHostingView(rootView: detail.frame(width: 336))
    // Send the click only to this offscreen fixture, never to the system event queue.
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: host.fittingSize),
        styleMask: .borderless, backing: .buffered, defer: false)
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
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
    // Measure is the only focusable control in the detail.
    let button = try #require(host.nextKeyView)
    let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
    #expect(await service.calls.isEmpty)
    func click(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
    }
    window.sendEvent(try click(.leftMouseDown))
    window.sendEvent(try click(.leftMouseUp))
    for _ in 0..<100 {
        if await !service.calls.isEmpty { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await service.calls == [machineID])
}

@Test @MainActor func anUnconfiguredHostNeverReceivesASpeedTestCommand() async throws {
    let service = TestService()
    let model = FleetModel(
        speedTest: { try await service.measure($0) },
        load: { try networkSnapshot(supported: false) })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    await model.runSpeedTest(for: machineID)
    #expect(await service.calls.isEmpty)
}

@Test @MainActor func speedTestRejectionsPreserveThePreviousResultAndDoNotBreakPolling() async throws {
    let service = TestService()
    await service.reject()
    let model = FleetModel(speedTest: { try await service.measure($0) }, load: { try await service.next() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    await model.runSpeedTest(for: machineID)
    await receive(model) { model.refresh() }
    #expect(await service.calls == [machineID])
    #expect(model.fleet.error == nil)
    guard case .failed(let error) = model.tests[machineID]?.phase else {
        Issue.record("Expected an authorization error")
        return
    }
    #expect(error.contains("servidor de pruebas"))
    #expect(model.tests[machineID]?.latest(model.selected?.network?.lastSpeedTest)?.downloadMbps == 942.12)
}

@Test @MainActor func confirmedFailureOverridesAnOlderRunningHeartbeat() async throws {
    let model = FleetModel(
        speedTest: { _ in throw SpeedTestIssue.uploadTooLarge },
        load: { try networkSnapshot() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    await model.runSpeedTest(for: machineID)
    let state = try #require(model.tests[machineID])
    let running = try #require(try networkSnapshot(running: true, cooldown: 53).machines[0].network)
    let phase = state.displayPhase(for: running, at: .now)
    #expect(phase == .failed(SpeedTestIssue.uploadTooLarge.message))
    #expect(phase.activity == nil)
    #expect(state.latest(running.lastSpeedTest)?.downloadMbps == 942.12)
    #expect(state.displayPhase(for: running, at: .now.addingTimeInterval(61)) == .measuring)
}

@Test func waitingForAnUnconfirmedResultEndsAndANewerReadingClearsTheError() throws {
    let idle = try #require(try networkSnapshot().machines[0].network)
    let active = try #require(try networkSnapshot(running: true).machines[0].network)
    let updated = previous.replacingOccurrences(of: "07:25:00", with: "07:27:00")
    let done = try #require(try networkSnapshot(last: updated).machines[0].network)
    let start = Date()
    var state = SpeedTestState(started: start, phase: .checking, result: idle.lastSpeedTest)
    #expect(state.displayPhase(for: active, at: start) == .measuring)
    state.reconcile(idle, at: start)
    #expect(state.displayPhase(for: idle, at: start) == .checking)
    #expect(state.displayPhase(for: active, at: start, live: false) == .checking)
    #expect(
        state.displayPhase(for: active, at: start.addingTimeInterval(31), live: false)
            == .failed("No se recibió un resultado nuevo."))
    #expect(
        state.displayPhase(for: idle, at: start.addingTimeInterval(31)) == .failed("No se recibió un resultado nuevo."))
    state.reconcile(done, at: start.addingTimeInterval(33))
    #expect(state.displayPhase(for: active, at: start.addingTimeInterval(34)) == .idle)
    #expect(state.result == done.lastSpeedTest)
}

@Test @MainActor func lostReplyIsRecoveredByPollingWithoutRetryingTheCommand() async throws {
    actor Service {
        var calls = 0
        func run() throws -> SpeedTestResult {
            calls += 1
            throw AgentError.network
        }
        func load() throws -> FleetSnapshot {
            if calls == 0 { return try networkSnapshot() }
            let updated = previous.replacingOccurrences(of: "07:25:00", with: "07:27:00")
            return try networkSnapshot(index: 1, cooldown: 47, last: updated)
        }
    }
    let service = Service()
    let model = FleetModel(speedTest: { _ in try await service.run() }, load: { try await service.load() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    await model.runSpeedTest(for: machineID)
    #expect(model.tests[machineID]?.phase == .checking)
    await receive(model) { model.refresh() }
    #expect(model.tests[machineID]?.phase == .idle)
    #expect(model.tests[machineID]?.result == model.selected?.network?.lastSpeedTest)
    await model.runSpeedTest(for: machineID)
    #expect(await service.calls == 1)
}

@Test(arguments: [false, true])
@MainActor func unsupportedOrAlreadyBusyMachinesCannotStartTests(_ running: Bool) async throws {
    let service = TestService()
    let model = FleetModel(
        speedTest: { try await service.measure($0) },
        load: {
            try networkSnapshot(running: running, supported: running)
        })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    await model.runSpeedTest(for: machineID)
    #expect(await service.calls.isEmpty)
}

@Test @MainActor func webTestsAlsoBlockManualTestsInTheMenu() async throws {
    let service = TestService()
    let model = FleetModel(speedTest: { try await service.measure($0) }, load: { try networkSnapshot(cooldown: 30) })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    model.selectedID = machineID
    let machine = try #require(model.selected)
    let received = try #require(model.fleet.receivedAt)
    #expect(model.speedTestWait(for: machine, at: received.addingTimeInterval(9)) == 21)
    #expect(model.speedTestWait(for: machine, at: received.addingTimeInterval(35)) == 0)
    await model.runSpeedTest(for: machineID)
    #expect(await service.calls.isEmpty)
}

@Test @MainActor func renderNetwork() async throws {
    let service = TestService()
    let model = FleetModel(speedTest: { try await service.measure($0) }, load: { try await service.next() })
    defer { model.show(false) }
    await receive(model) { model.show(true) }
    for _ in 1...7 { await receive(model) { model.refresh() } }
    let history = model.fleet.history[machineID]
    let machine = try #require(model.machines.first)
    let size = PanelLayout.size(count: 5, availableHeight: 900, networkCount: 5)
    #expect(size.height == PanelLayout.header + 5 * (PanelLayout.row + PanelLayout.networkRow) + PanelLayout.footer)
    #expect(PanelLayout.size(count: 10, availableHeight: 600, networkCount: 10).height <= 600)
    #expect(history.count == 8)
    let loss = try #require(try networkSnapshot(index: 7, loss: 100).machines.first)
    let active = try #require(try networkSnapshot(index: 7, running: true, cooldown: 53).machines.first)
    let rejected = FleetModel(
        speedTest: { _ in throw SpeedTestIssue.uploadTooLarge },
        load: { try networkSnapshot(index: 7) })
    defer { rejected.show(false) }
    await receive(rejected) { rejected.show(true) }
    rejected.selectedID = machineID
    await rejected.runSpeedTest(for: machineID)
    for scheme in [ColorScheme.light, .dark] {
        func render<V: View>(_ name: String, _ view: V, height: CGFloat) throws {
            let frame = view.frame(width: PanelLayout.width - 20, height: height)
                .background(Palette.surface).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: frame)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == 724)
            #expect(image.height == Int(height * 2))
            if let directory = ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] {
                let url = URL(fileURLWithPath: directory).appending(path: "network-\(name)-\(scheme).png")
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            }
        }
        for item in [machine, loss] {
            let row = MachineRow(
                machine: item, name: item.name, condition: .live, sample: Sample(item),
                history: history, favorite: false, open: {})
            try render(
                item.network?.packetLossPercent == 0 ? "row" : "loss", row,
                height: PanelLayout.row + PanelLayout.networkRow)
        }
        let detail = MachineDetail(model: model, machine: machine, now: .now)
        try render("detail", detail, height: 525)
        try render("active", MachineDetail(model: model, machine: active, now: .now), height: 525)
        try render("rejected", MachineDetail(model: rejected, machine: active, now: .now), height: 550)
    }
    #expect(await service.calls.isEmpty)
}
