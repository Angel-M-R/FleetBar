import Foundation

/// Names and PIDs are kept only while viewing the machine.
public struct ProcessReading: Decodable, Sendable, Identifiable, Equatable {
    public let pid: Int
    public var id: Int { pid }
    public let name: String
    public let cpuPercent: Double
    public let rssBytes: Int
    /// The agent seals the PID with its start time. Missing for processes it cannot end.
    let token: String?
    /// The process was already asked to quit, so the next step is to force it.
    public let endRequested: Bool
    public var canEnd: Bool { token != nil }

    private enum Keys: CodingKey { case pid, name, cpuPercent, rssBytes, token, endRequested }

    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: Keys.self)
        pid = try data.decode(Int.self, forKey: .pid)
        cpuPercent = try data.decode(Double.self, forKey: .cpuPercent)
        rssBytes = try data.decode(Int.self, forKey: .rssBytes)
        token = try data.decodeIfPresent(String.self, forKey: .token)
        endRequested = try data.decodeIfPresent(Bool.self, forKey: .endRequested) ?? false
        let raw = try data.decode(String.self, forKey: .name)
        guard (1...Int(Int32.max)).contains(pid), raw.unicodeScalars.count <= 256,
            cpuPercent.isFinite, cpuPercent >= 0, rssBytes >= 0,
            token.map({ (1...128).contains($0.utf8.count) }) ?? true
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
