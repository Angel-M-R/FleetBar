import Foundation

/// Old readings stay available, but they must never look live.
public struct LiveFleet: Sendable {
    public private(set) var machines: [Machine] = []
    public private(set) var history = FleetHistory()
    public private(set) var receivedAt: Date?
    public private(set) var error: AgentError?
    private var latest: [UUID: Sample] = [:]
    private let capacities: [UUID: DiskCapacity]

    public init(capacities: [UUID: DiskCapacity] = [:]) {
        self.capacities = capacities
    }

    public mutating func receive(_ snapshot: FleetSnapshot, at date: Date) {
        history.record(snapshot, capacities: capacities)
        let previous = Dictionary(uniqueKeysWithValues: machines.map { ($0.id, $0) })
        machines = snapshot.machines.map { machine in
            guard machine.status != .online, let known = previous[machine.id] else { return machine }
            return machine.keepingReadings(of: known)
        }
        let ids = Set(machines.map(\.id))
        latest = latest.filter { ids.contains($0.key) }
        for machine in snapshot.machines {
            if let sample = Sample(machine, capacity: capacities[machine.id]) { latest[machine.id] = sample }
        }
        receivedAt = date
        error = nil
    }

    public mutating func fail(_ error: AgentError) {
        self.error = error
    }

    public func condition(of machine: Machine, at date: Date) -> Condition {
        guard error == nil, let receivedAt else { return .stale }
        return machine.condition(secondsSinceRead: date.timeIntervalSince(receivedAt))
    }

    public func sample(for machine: Machine, at date: Date) -> Sample? {
        condition(of: machine, at: date) == .live ? Sample(machine, capacity: capacities[machine.id]) : nil
    }

    /// The last known readings, whatever their age. Show them next to the condition.
    public func lastSample(for machine: Machine) -> Sample? { latest[machine.id] }

    public func onlineCount(at date: Date) -> Int {
        machines.filter { condition(of: $0, at: date) == .live }.count
    }
}

public enum ReadingText {
    public static let missing = "—"

    public static func elapsed(since date: Date, at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "hace \(seconds) s"
        case ..<3600: return "hace \(seconds / 60) min"
        case ..<86400: return "hace \(seconds / 3600) h"
        default: return "hace \(seconds / 86400) d"
        }
    }

    public static func percent(_ value: Double?) -> String {
        guard let value else { return missing }
        if value > 0 && value < 1 { return "<1%" }
        return "\(Int(value.rounded()))%"
    }

    public static func degrees(_ value: Double?) -> String {
        guard let value else { return missing }
        return "\(Int(value.rounded())) °C"
    }

    public static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.locale(Locale(identifier: "es_ES")).precision(.fractionLength(0...digits)))
    }

    public static func space(_ gib: Double?) -> String {
        guard let gib else { return missing }
        if gib >= 1024 { return "\(number(gib / 1024, digits: 2)) TiB" }
        return "\(number(gib)) GiB"
    }

    public static func free(_ gib: Double?, inGiB: Bool = false) -> String {
        guard let gib else { return missing }
        let value = inGiB ? "\(number(gib)) GiB" : space(gib)
        return "\(value) \(gib == 1 || (!inGiB && gib == 1024) ? "libre" : "libres")"
    }

    public static func used(_ usage: DiskUsage) -> String {
        let total = usage.capacity.totalGiB
        let tib = usage.usedGiB >= 1024
        let unit = tib ? "TiB" : "GiB"
        let used = number(tib ? usage.usedGiB / 1024 : usage.usedGiB, digits: tib ? 2 : 1)
        let capacity = number(tib ? total / 1024 : total, digits: tib ? 2 : 1)
        return "\(used) de \(capacity) \(unit) usados"
    }

    public static func diskPercent(_ usage: DiskUsage) -> String {
        let value = usage.usedPercent
        if value >= 99.5 && value < 100 { return ">99%" }
        return percent(value)
    }

    public static func disk(free: Double?, usage: DiskUsage?) -> String {
        func withLevel(_ text: String, _ level: ReadingLevel) -> String {
            level == .normal ? text : "\(text) (\(level.rawValue))"
        }
        let available = self.free(free, inGiB: usage.map { $0.usedGiB < 1024 } ?? false)
        var readings = [withLevel(available, .freeSpace(free))]
        if let usage {
            let percent = withLevel("\(diskPercent(usage)) de uso", .utilization(usage.usedPercent))
            readings.insert("\(percent), \(used(usage))", at: 0)
            if usage.capacity.reservedGiB >= 0.05 {
                readings.append("\(space(usage.capacity.reservedGiB)) reservados por el sistema")
            }
        }
        return readings.joined(separator: ", ")
    }
}
