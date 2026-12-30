/// Geometry of the volume that contains the agent's data directory. On
/// filesystems with reserved blocks, available space excludes those blocks.
public struct DiskCapacity: Sendable, Equatable {
    public let totalGiB: Double
    public let reservedGiB: Double

    public init?(totalGiB: Double, reservedGiB: Double = 0) {
        guard totalGiB.isFinite, totalGiB > 0, (0..<totalGiB).contains(reservedGiB) else { return nil }
        self.totalGiB = totalGiB
        self.reservedGiB = reservedGiB
    }

    public func usage(availableGiB: Double) -> DiskUsage? {
        let usable = totalGiB - reservedGiB
        // The heartbeat rounds to 0.1 GiB. Allow half a step on an empty
        // volume, but never invent a percentage for an outgrown capacity.
        guard availableGiB >= 0, availableGiB <= usable + 0.05 else { return nil }
        return DiskUsage(usedGiB: max(0, usable - availableGiB), capacity: self)
    }
}

public struct DiskUsage: Sendable, Equatable {
    public let usedGiB: Double
    public let capacity: DiskCapacity
    public var usedPercent: Double { usedGiB / capacity.totalGiB * 100 }
}
