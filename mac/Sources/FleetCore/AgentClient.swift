import Foundation

public enum SpeedTestIssue: String, Error, Equatable, Sendable {
    case uploadTooLarge, upload, download, timeout, storage

    public var message: String {
        switch self {
        case .uploadTooLarge: "El servidor rechazó el tamaño de la subida (HTTP 413)."
        case .upload: "El servidor no pudo completar la subida."
        case .download: "El servidor no pudo completar la descarga."
        case .timeout: "Se agotó el tiempo de la prueba."
        case .storage: "El agente no pudo guardar la prueba."
        }
    }
}

public enum ProcessIssue: String, Error, Equatable, Sendable {
    case changed, protected, notRequested

    public var message: String {
        switch self {
        case .changed: "El proceso ya había terminado o ha cambiado."
        case .protected: "El agente no puede cerrar este proceso."
        case .notRequested: "Pide primero el cierre normal."
        }
    }
}

public enum AgentError: Error, Equatable, Sendable {
    case setup, forbidden, rateLimited, unavailable, invalidResponse, network

    static func remote(_ code: String) -> any Error {
        if let issue = SpeedTestIssue(rawValue: code) { return issue }
        if let issue = ProcessIssue(rawValue: code) { return issue }
        switch code {
        case "disabled": return AgentError.forbidden
        case "cooldown": return AgentError.rateLimited
        default: return AgentError.unavailable
        }
    }

    public var message: String {
        switch self {
        case .setup: "Falta el agente de FleetBar."
        case .forbidden: "Este equipo no admite la operación."
        case .rateLimited: "Espera un minuto para repetir la operación."
        case .unavailable: "El agente no está disponible."
        case .invalidResponse: "El agente envió datos que no se pueden leer."
        case .network: "Se ha perdido la conexión con el agente."
        }
    }

    public var retryDelay: TimeInterval {
        switch self {
        case .setup, .forbidden, .rateLimited: 60
        default: 15
        }
    }
}

private struct Metrics: Decodable, Sendable {
    let os: String
    let cpu: Machine.CPU?
    let memory: Machine.Memory?
    let disk: Machine.Disk?
    let network: NetworkReading?
    let processesSupported: Bool
    let disksSupported: Bool?
}

private struct Rankings: Decodable, Sendable {
    let byCpu: [ProcessReading]
    let byMemory: [ProcessReading]
}

private struct SignalReply: Decodable, Sendable { let sent: Bool }

/// Only the Mac assigns identities and timestamps. Agent responses cannot
/// introduce new destinations or replace the readings of another host.
public actor AgentClient {
    public static let localID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private var sessions: [UUID: AgentSession] = [:]
    private var lastSeen: [UUID: Date] = [:]
    private let makeCommand: @Sendable (String?) throws -> AgentCommand

    public init() {
        makeCommand = { try $0.map(AgentCommand.ssh) ?? .local }
    }

    init(command: @escaping @Sendable (String?) throws -> AgentCommand) { makeCommand = command }

    public func load(remotes: [RemoteHost]) async throws -> FleetSnapshot {
        var ids: Set<UUID> = [Self.localID]
        guard remotes.allSatisfy({ RemoteHost.valid($0.alias) && ids.insert($0.id).inserted })
        else { throw AgentError.setup }

        for key in sessions.keys where !ids.contains(key) {
            let removed = sessions.removeValue(forKey: key)
            lastSeen[key] = nil
            await removed?.close()
        }
        let targets = [(Self.localID, "Este Mac")] + remotes.map { ($0.id, $0.alias) }
        let readings = try await withThrowingTaskGroup(of: (UUID, Metrics?, Date).self) { group in
            for (id, name) in targets {
                let command = try makeCommand(id == Self.localID ? nil : name)
                let session = sessions[id] ?? AgentSession(command: command)
                sessions[id] = session
                group.addTask {
                    do {
                        let value = try await session.request(.sample, as: Metrics.self)
                        return (id, value, Date())
                    } catch {
                        try Task.checkCancellation()
                        if id == Self.localID && remotes.isEmpty { throw error }
                        return (id, nil, Date())
                    }
                }
            }
            var result: [UUID: (Metrics, Date)] = [:]
            for try await (id, value, date) in group {
                if let value { result[id] = (value, date) }
            }
            return result
        }
        try Task.checkCancellation()
        let now = Date()
        let machines = targets.map { id, name in
            let sample = readings[id]
            let data = sample?.0
            if let date = sample?.1 { lastSeen[id] = date }
            return Machine(
                id: id, name: name, os: data?.os, status: data == nil ? .offline : .online,
                lastHeartbeatAt: lastSeen[id], ageSeconds: sample.map { max(0, Int(now.timeIntervalSince($0.1))) },
                cpu: data?.cpu, memory: data?.memory, disk: data?.disk, network: data?.network,
                processesSupported: data?.processesSupported ?? false, disksSupported: data?.disksSupported)
        }
        return FleetSnapshot(readAt: now, machines: machines)
    }

    public func listDisks(machineID: UUID) async throws -> DiskInventory {
        guard let session = sessions[machineID] else { throw AgentError.unavailable }
        return try await session.request(.disks, as: DiskInventory.self)
    }

    public func topProcesses(machineID: UUID) async throws -> ProcessSnapshot {
        guard let session = sessions[machineID] else { throw AgentError.unavailable }
        let lists = try await session.request(.processes, as: Rankings.self)
        guard
            [lists.byCpu, lists.byMemory].allSatisfy({ rows in
                rows.count <= 10 && Set(rows.map(\.pid)).count == rows.count
            })
        else { throw AgentError.invalidResponse }
        return ProcessSnapshot(machineId: machineID, sampledAt: .now, byCpu: lists.byCpu, byMemory: lists.byMemory)
    }

    /// Asks the process to quit, or forces it if it was already asked. Never retried.
    public func endProcess(machineID: UUID, process: ProcessReading) async throws {
        guard let session = sessions[machineID], let token = process.token else { throw AgentError.unavailable }
        let target = ProcessTarget(pid: process.pid, token: token, force: process.endRequested)
        let reply = try await session.request(.endProcess, as: SignalReply.self, target: target)
        guard reply.sent else { throw AgentError.invalidResponse }
    }

    public func runSpeedTest(machineID: UUID) async throws -> SpeedTestResult {
        guard let session = sessions[machineID] else { throw AgentError.forbidden }
        return try await session.request(.speedTest, as: SpeedTestResult.self)
    }

    public func close() async {
        for session in sessions.values { await session.close() }
    }
}
