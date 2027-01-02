import Foundation

public struct FleetSnapshot: Decodable, Sendable {
    public let readAt: Date
    public let machines: [Machine]

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { input in
            let value = try input.singleValueContainer().decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
                return date
            }
            return try Date.ISO8601FormatStyle().parse(value)
        }
        return decoder
    }

    public static func decode(_ data: Data) throws -> Self {
        let snapshot = try decoder.decode(Self.self, from: data)
        guard Set(snapshot.machines.map(\.id)).count == snapshot.machines.count else {
            throw AgentError.invalidResponse
        }
        return snapshot
    }
}

public struct Machine: Decodable, Identifiable, Sendable {
    public enum Status: String, Decodable, Sendable {
        case online, unresponsive, offline
    }

    public struct CPU: Decodable, Sendable {
        public let cores: Int
        public let usedPercent: Double?
        public let load1m: Double?
        public let temperatureC: Double?
        public let logicalPercent: [Double?]?

        private enum Keys: CodingKey { case cores, usedPercent, load1m, temperatureC, logicalPercent }

        public init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: Keys.self)
            cores = try data.decode(Int.self, forKey: .cores)
            usedPercent = try data.decodeIfPresent(Double.self, forKey: .usedPercent)
            load1m = try data.decodeIfPresent(Double.self, forKey: .load1m)
            temperatureC = try data.decodeIfPresent(Double.self, forKey: .temperatureC)
            // Never shift indices or discard the whole host for a malformed optional sample.
            if (1...1024).contains(cores),
                let values = try? data.decode([Double?].self, forKey: .logicalPercent),
                values.count == cores
            {
                logicalPercent = values.map { value in value.flatMap { (0...100).contains($0) ? $0 : nil } }
            } else {
                logicalPercent = nil
            }
        }
    }

    public struct Memory: Decodable, Sendable {
        public let totalGiB: Double
        public let availableGiB: Double
        public let usedPercent: Double
    }

    public struct Disk: Decodable, Sendable {
        public let availableGiB: Double
        public let totalGiB: Double?
        public let reservedGiB: Double?

        func usage(fallback: DiskCapacity?) -> DiskUsage? {
            if let totalGiB {
                return DiskCapacity(totalGiB: totalGiB, reservedGiB: reservedGiB ?? 0)?
                    .usage(availableGiB: availableGiB)
            }
            return fallback?.usage(availableGiB: availableGiB)
        }
    }

    public let id: UUID
    public let name: String
    public let os: String?
    public let status: Status
    public let lastHeartbeatAt: Date?
    public let ageSeconds: Int?
    public let cpu: CPU?
    public let memory: Memory?
    public let disk: Disk?
    public let network: NetworkReading?
    public let processesSupported: Bool?
    public let disksSupported: Bool?

    public var operatingSystem: String {
        switch os {
        case "darwin": "macOS"
        case "linux": "Linux"
        case "win32": "Windows"
        default: os ?? ""
        }
    }

    /// An unreachable host sends no metrics. Keep the ones it sent before.
    func keepingReadings(of known: Machine) -> Machine {
        Machine(
            id: id, name: name, os: os ?? known.os, status: status,
            lastHeartbeatAt: lastHeartbeatAt ?? known.lastHeartbeatAt, ageSeconds: ageSeconds,
            cpu: cpu ?? known.cpu, memory: memory ?? known.memory, disk: disk ?? known.disk,
            network: network ?? known.network, processesSupported: processesSupported,
            disksSupported: disksSupported)
    }

    // Account for the initial age reported by the client. Time spent asleep on the Mac
    // must count too, even if the status item still has a cached response.
    public func condition(secondsSinceRead elapsed: TimeInterval) -> Condition {
        switch status {
        case .offline: return .offline
        case .unresponsive: return .stale
        case .online:
            guard let ageSeconds, lastHeartbeatAt != nil else { return .waiting }
            return Double(ageSeconds) + max(0, elapsed) > 15 ? .stale : .live
        }
    }
}

public enum Condition: String, Sendable {
    case live = "En línea"
    case waiting = "Sin muestra"
    case stale = "Sin datos recientes"
    case offline = "Desconectado"
}

/// Keep only actual samples. Two requests can observe the same heartbeat.
public struct Sample: Sendable, Equatable {
    public let time: Date
    public let cpu: Double?
    public let logicalPercent: [Double?]?
    public let ram: Double?
    public let temperature: Double?
    public let freeSpace: Double?
    public let diskUsage: DiskUsage?
    public let network: NetworkReading?
    public var download: Double? { network?.rxBytesPerSecond }
    public var upload: Double? { network?.txBytesPerSecond }

    public init?(_ machine: Machine, capacity: DiskCapacity? = nil) {
        guard machine.condition(secondsSinceRead: 0) == .live,
            let time = machine.lastHeartbeatAt
        else { return nil }
        self.time = time
        cpu = machine.cpu?.usedPercent.flatMap { (0...100).contains($0) ? $0 : nil }
        logicalPercent = machine.cpu?.logicalPercent
        ram = (machine.memory?.usedPercent).flatMap { (0...100).contains($0) ? $0 : nil }
        temperature = machine.cpu?.temperatureC.flatMap { $0 > 0 && $0 <= 130 ? $0 : nil }
        freeSpace = (machine.disk?.availableGiB).flatMap { $0 >= 0 ? $0 : nil }
        diskUsage = machine.disk?.usage(fallback: capacity)
        network = machine.network
    }
}

public struct FleetHistory: Sendable {
    public static let period: TimeInterval = 300
    private var entries: [UUID: [Sample]] = [:]

    public init() {}

    public mutating func record(_ snapshot: FleetSnapshot, capacities: [UUID: DiskCapacity] = [:]) {
        let cutoff = snapshot.readAt.addingTimeInterval(-Self.period)
        let ids = Set(snapshot.machines.map(\.id))
        entries = entries.filter { ids.contains($0.key) }
        for machine in snapshot.machines {
            var samples = (entries[machine.id] ?? []).filter { $0.time >= cutoff }
            if let sample = Sample(machine, capacity: capacities[machine.id]), sample.time >= cutoff,
                samples.last.map({ $0.time < sample.time }) ?? true
            {
                samples.append(sample)
            }
            entries[machine.id] = Array(samples.suffix(61))
        }
    }

    public subscript(_ id: UUID) -> [Sample] { entries[id] ?? [] }
}
