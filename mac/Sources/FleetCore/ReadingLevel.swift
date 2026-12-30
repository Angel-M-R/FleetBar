/// Classification follows the displayed precision. E.g. 89.7% is shown as 90%.
public enum ReadingLevel: String, Sendable {
    case missing = "Sin datos"
    case normal = "Normal"
    case elevated = "Atención"
    case high = "Alerta"
    case critical = "Nivel crítico"

    public static func utilization(_ value: Double?) -> Self {
        guard let value else { return .missing }
        switch value.rounded() {
        case 90...: return .critical
        case 80...: return .high
        case 70...: return .elevated
        default: return .normal
        }
    }

    public static func temperature(_ value: Double?) -> Self {
        guard let value else { return .missing }
        switch value.rounded() {
        case 95...: return .critical
        case 85...: return .high
        case 75...: return .elevated
        default: return .normal
        }
    }

    public static func freeSpace(_ gib: Double?) -> Self {
        guard let gib, gib.isFinite, gib >= 0 else { return .missing }
        // Use the same precision as the displayed amount of free space.
        switch (gib * 10).rounded(.toNearestOrEven) / 10 {
        case ...20: return .critical
        case ...30: return .high
        case ...50: return .elevated
        default: return .normal
        }
    }

    public var needsAttention: Bool { self != .normal && self != .missing }
}
