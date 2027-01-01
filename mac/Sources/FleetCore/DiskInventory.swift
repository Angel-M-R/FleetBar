import Foundation

/// Filesystems that share a capacity (for example, APFS volumes) arrive once.
/// A physical disk may instead have several independently sized filesystems.
public struct DiskInventory: Decodable, Equatable, Sendable {
    public struct Volume: Decodable, Equatable, Identifiable, Sendable {
        public let id: String
        public let disk: String?
        public let name: String
        public let primary: Bool
        public let usage: DiskUsage
        public let availableGiB: Double

        private enum Keys: CodingKey {
            case id, disk, name, primary, totalBytes, availableBytes, reservedBytes
        }

        public init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: Keys.self)
            id = try data.decode(String.self, forKey: .id)
            disk = try data.decodeIfPresent(String.self, forKey: .disk)
            name = try data.decode(String.self, forKey: .name)
            primary = try data.decode(Bool.self, forKey: .primary)
            let total = try data.decode(UInt64.self, forKey: .totalBytes)
            let reserved = try data.decode(UInt64.self, forKey: .reservedBytes)
            let free = try data.decode(UInt64.self, forKey: .availableBytes)
            guard deviceID(id), disk.map(deviceID) ?? true, !name.trimmingCharacters(in: .whitespaces).isEmpty,
                name.utf16.count <= 128, name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                total <= maxBytes, reserved < total, free <= total - reserved,
                let capacity = DiskCapacity(totalGiB: gib(total), reservedGiB: gib(reserved)),
                let reading = capacity.usage(availableGiB: gib(free))
            else { throw invalidInventory(decoder) }
            usage = reading
            availableGiB = gib(free)
        }
    }

    public struct Unmounted: Decodable, Equatable, Identifiable, Sendable {
        public let disk: String
        public var id: String { disk }
        public var totalGiB: Double { gib(totalBytes) }
        fileprivate let totalBytes: UInt64
    }

    public let volumes: [Volume]
    public let unmounted: [Unmounted]
    public let partial: Bool

    /// A logical volume can span physical drives. Avoid guessing the device count.
    public var diskCount: Int? {
        guard !partial, volumes.allSatisfy({ $0.disk != nil }) else { return nil }
        return Set(volumes.compactMap(\.disk)).count + unmounted.count
    }

    private enum Keys: CodingKey { case volumes, unmounted, partial }

    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: Keys.self)
        volumes = try data.decode([Volume].self, forKey: .volumes)
        unmounted = try data.decode([Unmounted].self, forKey: .unmounted)
        partial = try data.decode(Bool.self, forKey: .partial)
        guard volumes.count <= 32, unmounted.count <= 32,
            Set(volumes.map(\.id)).count == volumes.count, volumes.filter(\.primary).count <= 1,
            Set(unmounted.map(\.disk)).count == unmounted.count,
            Set(volumes.compactMap(\.disk)).isDisjoint(with: unmounted.map(\.disk)),
            unmounted.allSatisfy({ deviceID($0.disk) && (1...maxBytes).contains($0.totalBytes) })
        else { throw invalidInventory(decoder) }
    }
}

private let maxBytes: UInt64 = (1 << 53) - 1
private func gib(_ bytes: UInt64) -> Double { Double(bytes) / 1_073_741_824 }

private func deviceID(_ value: String) -> Bool {
    (1...64).contains(value.utf8.count)
        && value.utf8.allSatisfy { c in
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
                || [43, 45, 46, 58, 95].contains(c)
        }
}

private func invalidInventory(_ decoder: Decoder) -> DecodingError {
    .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid disk inventory"))
}
