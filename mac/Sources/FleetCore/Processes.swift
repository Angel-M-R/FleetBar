import Foundation

/// Read-only process cards. Names and PIDs are kept only while viewing the machine.
public struct ProcessReading: Decodable, Sendable, Identifiable, Equatable {
    public let pid: Int
    public var id: Int { pid }
    public let name: String
    public let cpuPercent: Double
    public let rssBytes: Int

    private enum Keys: CodingKey { case pid, name, cpuPercent, rssBytes }

    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: Keys.self)
        pid = try data.decode(Int.self, forKey: .pid)
        cpuPercent = try data.decode(Double.self, forKey: .cpuPercent)
        rssBytes = try data.decode(Int.self, forKey: .rssBytes)
        let raw = try data.decode(String.self, forKey: .name)
        guard (1...Int(Int32.max)).contains(pid), raw.unicodeScalars.count <= 256,
            cpuPercent.isFinite, cpuPercent >= 0, rssBytes >= 0
        else { throw AgentError.invalidResponse }
        let clean = raw.components(separatedBy: .controlCharacters.union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        name = clean.isEmpty ? "Proceso \(pid)" : clean
    }

    public var cpuText: String {
        if cpuPercent > 0 && cpuPercent < 0.1 { return "<0,1%" }
        return "\(ReadingText.number(cpuPercent))%"
    }

    public var memoryText: String {
        if rssBytes == 0 { return "0 B" }
        if rssBytes < 1_048_576 { return "<1 MiB" }
        if rssBytes < 1_073_741_824 {
            return "\(ReadingText.number(Double(rssBytes) / 1_048_576, digits: 0)) MiB"
        }
        return ReadingText.space(Double(rssBytes) / 1_073_741_824)
    }
}

public struct ProcessSnapshot: Decodable, Sendable, Equatable {
    public let machineId: UUID
    public let sampledAt: Date
    public let byCpu: [ProcessReading]
    public let byMemory: [ProcessReading]
}
