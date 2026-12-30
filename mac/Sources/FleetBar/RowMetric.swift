import Foundation

enum RowMetric: String, CaseIterable, Identifiable {
    case cpu, ram, cpuTrend, temperature, diskUsage, diskFree, download, upload, ping, loss, lastTest

    var id: String { rawValue }
    static let key = "machineRowMetrics"
    static let standard = Set(allCases).subtracting([.lastTest])
    static let network: Set<Self> = [.download, .upload, .ping, .loss]

    static func selection(from defaults: UserDefaults) -> Set<Self> {
        guard let stored = defaults.stringArray(forKey: key) else { return standard }
        return Set(stored.compactMap(Self.init(rawValue:)))
    }

    var title: String {
        switch self {
        case .cpu: "Uso de CPU"
        case .ram: "Uso de RAM"
        case .cpuTrend: "Gráfica de CPU"
        case .temperature: "Temperatura de CPU"
        case .diskUsage: "Porcentaje en uso"
        case .diskFree: "Espacio libre"
        case .download: "Descarga"
        case .upload: "Subida"
        case .ping: "Ping"
        case .loss: "Pérdida de paquetes"
        case .lastTest: "Última prueba de velocidad"
        }
    }
}

extension Set where Element == RowMetric {
    var hasMeters: Bool { contains(.cpu) || contains(.ram) }
    var hasDisk: Bool { contains(.diskUsage) || contains(.diskFree) }
    var hasDetails: Bool { contains(.temperature) || hasDisk }
    var hasTraffic: Bool { !isDisjoint(with: RowMetric.network) }
}
