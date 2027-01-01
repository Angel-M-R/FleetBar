import FleetCore
import SwiftUI
import Testing

@testable import FleetBar

// The screenshots exercise the same Panel and real interaction as the app.
// No machine, SSH config, saved preference or process from the host is read.
private actor DemoFeed {
    private var tick = -48
    private let end = Date()
    private let ids = (0..<5).map { _ in UUID() }

    func next() throws -> FleetSnapshot {
        defer { tick = min(tick + 1, 0) }
        let time = end.addingTimeInterval(Double(tick * 5)).ISO8601Format()
        let names = ["Build Server", "Este Mac", "Media Server", "NAS", "Studio"]
        let hosts = names.enumerated().map { index, name -> [String: Any] in
            let x = Double(tick) + Double(index * 9)
            let noise = Double((tick * tick * 79 + index * 149) % 23) - 11
            let wave = 13 * sin(x / 4.1) + 10 * sin(x * 0.7)
            let burst = abs(tick + index * 6 + 13) < 4 ? 25 : 0
            let base = [51, 22, 38, 6, 79][index] + Int(wave + noise) + burst
            let cores = [98, 72, 11, 86, 54, 80, 14, 35, 91, 23, 71, 4, 88, 85, 10, 34]
            let values = cores.enumerated().map { i, target -> Int in
                if tick == 0 && index == 0 { return target }
                let phase = Double(i) * 1.7 + x * 0.41
                let delta = 0.53 * Double(target - 53) + 22 * sin(phase)
                let noise = Double(abs(97 * i + 71 * tick * tick) % 25) - 12
                return min(100, max(0, base + Int(delta + noise)))
            }
            let cpu = Double(values.reduce(0, +)) / Double(values.count)
            let ram = [67, 43, 76, 24, 57][index] + Int(4 * sin(x / 9)) + (tick < -32 ? -12 : 0)
            let capacity = [512, 512, 1024, 8192, 256][index]
            let free = [184, 276, 270, 3172, 17][index]
            let temp = [61, 43, 52, 36, 78][index] + Int(wave / 2) + (burst / 3) + tick % 4
            let rx = [12_300_000, 724_000, 108_000, 9_600_000, 21_200_000][index]
            let tx = [845_000, 310_000, 7_200_000, 195_000, 3_900_000][index]
            let network: [String: Any] = [
                "rxBytesPerSecond": Double(rx) * (1 + sin(x * 0.8) * 0.6 + sin(x * 0.25) * 0.35),
                "txBytesPerSecond": Double(tx) * (1 + sin(x * 0.35) * 0.65 + sin(x * 2.4) * 0.29),
                "latencyMs": [9, 2, 14, 3, 5][index], "packetLossPercent": 0, "probedAt": time,
            ]
            return [
                "id": ids[index].uuidString, "name": name, "os": index == 1 || index == 4 ? "darwin" : "linux",
                "status": "online", "ageSeconds": 0, "lastHeartbeatAt": time, "processesSupported": true,
                "cpu": [
                    "cores": values.count, "logicalPercent": values, "usedPercent": cpu,
                    "load1m": 7.24, "temperatureC": temp,
                ] as [String: Any],
                "memory": ["totalGiB": 32, "availableGiB": Double(100 - ram) * 0.32, "usedPercent": ram]
                    as [String: Any],
                "disk": ["availableGiB": free, "totalGiB": capacity], "disksSupported": true, "network": network,
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: ["readAt": time, "machines": hosts])
        return try FleetSnapshot.decode(data)
    }
}

@MainActor private func demoModel(_ defaults: UserDefaults) async -> FleetModel {
    let feed = DemoFeed()
    let model = FleetModel(defaults: defaults, load: { try await feed.next() })
    for index in 0...48 {
        await withCheckedContinuation { loaded in
            model.didChange = {
                model.didChange = nil
                loaded.resume()
            }
            if index == 0 { model.show(true) } else { model.refresh() }
        }
    }
    return model
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FLEETBAR_RENDER_DIR"] != nil))
@MainActor func renderReadme() async throws {
    let domain = "FleetBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let list = await demoModel(defaults)
    let detail = await demoModel(defaults)
    defer {
        list.show(false)
        detail.show(false)
    }
    let server = try #require(detail.machines.first)
    detail.selectedID = server.id
    #expect(detail.fleet.history[server.id].count == 49)
    let size = PanelLayout.size(count: 5, availableHeight: 950, networkCount: 5)
    let margin: CGFloat = 26
    let gap: CGFloat = 20
    for scheme in [ColorScheme.light, .dark] {
        let dark = scheme == .dark
        let start = dark ? Color(red: 0.11, green: 0.29, blue: 0.51) : Color(red: 0.77, green: 0.89, blue: 1)
        let end = dark ? Color(red: 0.1, green: 0.11, blue: 0.21) : Color(red: 0.87, green: 0.86, blue: 0.98)
        let screenshot = HStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { index in
                Panel(model: index == 0 ? list : detail, size: size, setLogin: {})
                    .background(.background)
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(.white.opacity(0.13)))
                    .shadow(color: .black.opacity(dark ? 0.34 : 0.17), radius: 11, y: 6)
            }
        }
        .padding(margin)
        .background(LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing))
        try await withOffscreenView(screenshot, scheme: scheme) { window, host in
            let click = NSPoint(x: margin + size.width + gap + 43, y: margin + size.height - 119)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: kind, location: click, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(260))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try saveView(host, name: "fleet-\(scheme)")
        }
    }
}
