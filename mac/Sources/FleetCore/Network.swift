import Foundation

/// A one-off Internet measurement. Interface byte counters are separate.
public struct SpeedTestResult: Decodable, Sendable, Equatable {
    public struct Transfer: Decodable, Sendable, Equatable {
        public let bytes: Int
        public let durationMs: Int

        public var summary: String {
            let size = bytes == 1_073_741_824 ? "1 GiB" : "\(ReadingText.number(Double(bytes) / 1_048_576)) MiB"
            return "\(size) en \(ReadingText.number(Double(durationMs) / 1000)) s"
        }
    }

    public let measuredAt: Date
    public let downloadMbps: Double
    public let uploadMbps: Double
    public let transfer: Transfer?

    private enum CodingKeys: CodingKey { case measuredAt, downloadMbps, uploadMbps, transfer }

    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        measuredAt = try data.decode(Date.self, forKey: .measuredAt)
        downloadMbps = try data.decode(Double.self, forKey: .downloadMbps)
        uploadMbps = try data.decode(Double.self, forKey: .uploadMbps)
        if let info = try? data.decode(Transfer.self, forKey: .transfer),
            (1...1_073_741_824).contains(info.bytes), info.durationMs > 0
        {
            transfer = info
        } else {
            transfer = nil
        }
        guard downloadMbps.isFinite, downloadMbps > 0, uploadMbps.isFinite, uploadMbps > 0 else {
            throw AgentError.invalidResponse
        }
    }

    public static func decode(_ data: Data) throws -> Self {
        try FleetSnapshot.decoder.decode(Self.self, from: data)
    }
}

public struct NetworkReading: Decodable, Sendable, Equatable {
    public let rxBytesPerSecond: Double?
    public let txBytesPerSecond: Double?
    public let latencyMs: Double?
    public let packetLossPercent: Double?
    public let probedAt: Date?
    public let speedTestSupported: Bool
    public let speedTestRunning: Bool
    public let speedTestCooldownSeconds: Int
    public let lastSpeedTest: SpeedTestResult?

    private enum CodingKeys: CodingKey {
        case rxBytesPerSecond, txBytesPerSecond, latencyMs, packetLossPercent, probedAt
        case speedTestSupported, speedTestRunning, speedTestCooldownSeconds, lastSpeedTest
    }

    public init(from decoder: Decoder) throws {
        // A bad optional field must not hide CPU, memory or other machines.
        let data = try? decoder.container(keyedBy: CodingKeys.self)
        func reading(_ key: CodingKeys, maximum: Double = .greatestFiniteMagnitude) -> Double? {
            guard let value = try? data?.decode(Double.self, forKey: key), (0...maximum).contains(value)
            else { return nil }
            return value
        }
        rxBytesPerSecond = reading(.rxBytesPerSecond)
        txBytesPerSecond = reading(.txBytesPerSecond)
        latencyMs = reading(.latencyMs)
        packetLossPercent = reading(.packetLossPercent, maximum: 100)
        probedAt = try? data?.decode(Date.self, forKey: .probedAt)
        speedTestSupported = (try? data?.decode(Bool.self, forKey: .speedTestSupported)) == true
        speedTestRunning = (try? data?.decode(Bool.self, forKey: .speedTestRunning)) == true
        speedTestCooldownSeconds = min(
            60, max(0, (try? data?.decode(Int.self, forKey: .speedTestCooldownSeconds)) ?? 0))
        lastSpeedTest = try? data?.decode(SpeedTestResult.self, forKey: .lastSpeedTest)
    }
}

extension ReadingText {
    public static func rate(_ bytes: Double?) -> String {
        guard var value = bytes, value.isFinite, value >= 0 else { return missing }
        let units = ["B/s", "kB/s", "MB/s", "GB/s", "TB/s"]
        var index = 0
        while value >= 999.5, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let digits = index == 0 || value >= 100 ? 0 : 1
        return "\(number(value, digits: digits)) \(units[index])"
    }

    public static func latency(_ ms: Double?) -> String {
        guard let ms else { return missing }
        return "\(number(ms, digits: ms < 100 ? 1 : 0)) ms"
    }

    public static func loss(_ percentage: Double?) -> String {
        guard let percentage else { return missing }
        return "\(number(percentage))%"
    }

    public static func megabits(_ value: Double) -> String {
        "\(number(value, digits: value < 1 ? 2 : 1)) Mbps"
    }

    public static func network(_ reading: NetworkReading) -> String {
        "Bajada \(rate(reading.rxBytesPerSecond)), subida \(rate(reading.txBytesPerSecond)), "
            + "latencia \(latency(reading.latencyMs)), pérdida de paquetes \(loss(reading.packetLossPercent))"
    }
}
