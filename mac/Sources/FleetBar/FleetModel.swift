import AppKit
import FleetCore
import SwiftUI

struct SpeedTestState {
    enum Phase: Equatable {
        case idle, measuring, checking
        case failed(String)

        var activity: String? {
            switch self {
            case .measuring: "Midiendo…"
            case .checking: "Comprobando…"
            case .idle, .failed: nil
            }
        }
    }

    var started: Date?
    var phase: Phase = .idle
    var result: SpeedTestResult?

    // A reply is newer than the running flag from the last five-second heartbeat.
    // The shared cooldown prevents another test from starting during that interval.
    // An old reading cannot tell whether a test is still running.
    func displayPhase(for network: NetworkReading, at now: Date, live: Bool = true) -> Phase {
        if live && network.speedTestRunning && (remaining(at: now) == 0 || phase == .checking) {
            return .measuring
        }
        if phase == .checking, let started, now.timeIntervalSince(started) >= 30 {
            return .failed("No se recibió un resultado nuevo.")
        }
        return phase
    }

    mutating func reconcile(_ network: NetworkReading, at now: Date) {
        guard phase != .measuring else { return }
        if let remote = network.lastSpeedTest, remote.measuredAt > (result?.measuredAt ?? .distantPast) {
            result = remote
            phase = .idle
        } else if network.speedTestRunning && remaining(at: now) == 0 {
            // A later test was started outside FleetBar.
            phase = .idle
        }
    }

    func remaining(at now: Date) -> Int {
        guard let started else { return 0 }
        return max(0, Int(ceil(60 - now.timeIntervalSince(started))))
    }

    func latest(_ remote: SpeedTestResult?) -> SpeedTestResult? {
        guard let result else { return remote }
        if let remote, remote.measuredAt >= result.measuredAt { return remote }
        return result
    }
}

enum MachineTab { case summary, processes }

@MainActor
final class FleetModel: ObservableObject {
    @Published private(set) var fleet: LiveFleet
    @Published private(set) var refreshing = false
    @Published var selectedID: UUID? {
        didSet {
            guard oldValue != selectedID else { return }
            showingDisks = false
            tab = .summary
            didChange?()
        }
    }
    @Published var tab: MachineTab = .summary {
        didSet {
            if tab != .summary { showingDisks = false }
            updateProcesses()
        }
    }
    @Published var showingSettings = false {
        didSet {
            guard oldValue != showingSettings else { return }
            if showingSettings { showingDisks = false }
            updateProcesses()
            didChange?()
        }
    }
    @Published var showingHosts = false {
        didSet {
            guard oldValue != showingHosts else { return }
            if showingHosts { selectedID = nil } else { pairing.cancel() }
            didChange?()
        }
    }
    @Published private(set) var remotes: [RemoteHost]
    @Published private(set) var fields: Set<RowMetric>
    let processes: ProcessMonitor
    let disks: DiskMonitor
    let pairing: PairingModel
    @Published var showingDisks = false {
        didSet { updateDisks() }
    }
    @Published var keepOpen = false {
        didSet { didChange?() }
    }
    @Published private(set) var favoriteID: UUID?
    @Published private(set) var aliases: [String: String]
    @Published private var order: [String]
    @Published private(set) var tests: [UUID: SpeedTestState] = [:]

    private let defaults: UserDefaults
    private let client: AgentClient
    private let load: @Sendable ([RemoteHost]) async throws -> FleetSnapshot
    private let speedTest: @Sendable (UUID) async throws -> SpeedTestResult
    private var pollTask: Task<Void, Never>?
    private var visible = false
    private var sleeping = false
    var didChange: (() -> Void)?

    init(
        defaults: UserDefaults = .standard,
        pairing: PairingModel = PairingModel(),
        readDisks: DiskMonitor.Reader? = nil,
        readProcesses: ProcessMonitor.Reader? = nil,
        endProcess: ProcessMonitor.Ender? = nil,
        speedTest: (@Sendable (UUID) async throws -> SpeedTestResult)? = nil,
        load: (@Sendable () async throws -> FleetSnapshot)? = nil
    ) {
        self.defaults = defaults
        self.pairing = pairing
        fields = RowMetric.selection(from: defaults)
        let client = AgentClient()
        self.client = client
        let saved = defaults.data(forKey: "remoteHosts") ?? Data()
        remotes = (try? JSONDecoder().decode([RemoteHost].self, from: saved)) ?? []
        processes = ProcessMonitor(
            read: readProcesses ?? { try await client.topProcesses(machineID: $0) },
            end: endProcess ?? { try await client.endProcess(machineID: $0, process: $1) })
        disks = DiskMonitor(read: readDisks ?? { try await client.listDisks(machineID: $0) })
        self.load = { remotes in
            if let load { return try await load() }
            return try await client.load(remotes: remotes)
        }
        self.speedTest = speedTest ?? { try await client.runSpeedTest(machineID: $0) }
        var capacities: [UUID: DiskCapacity] = [:]
        for (key, value) in defaults.dictionary(forKey: "diskVolumes") ?? [:] {
            guard let id = UUID(uuidString: key), let volume = value as? [String: Double],
                let total = volume["totalGiB"], let reserved = volume["reservedGiB"]
            else { continue }
            capacities[id] = DiskCapacity(totalGiB: total, reservedGiB: reserved)
        }
        fleet = LiveFleet(capacities: capacities)
        favoriteID = defaults.string(forKey: "favoriteID").flatMap(UUID.init(uuidString:))
        aliases = defaults.dictionary(forKey: "machineNames") as? [String: String] ?? [:]
        order = defaults.stringArray(forKey: "machineOrder") ?? []
        pairing.didChange = { [weak self] in self?.didChange?() }
    }

    func pairPhone() {
        let known = Dictionary(uniqueKeysWithValues: machines.map { ($0.id, name(for: $0)) })
        let places = Dictionary(uniqueKeysWithValues: machines.enumerated().map { ($1.id, $0) })
        let remote = remotes.map {
            PairingModel.Target(id: $0.id, name: known[$0.id] ?? aliases[$0.id.uuidString] ?? $0.alias, alias: $0.alias)
        }
        let local = PairingModel.Target(
            id: AgentClient.localID,
            name: aliases[AgentClient.localID.uuidString] ?? Host.current().localizedName ?? "Mac", alias: nil)
        pairing.start(
            targets: remote.sorted { places[$0.id] ?? .max < places[$1.id] ?? .max } + [local])
    }

    /// The chosen order first. New machines follow by name.
    var machines: [Machine] {
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return fleet.machines.sorted {
            let a = places[$0.id.uuidString] ?? .max
            let b = places[$1.id.uuidString] ?? .max
            if a != b { return a < b }
            let comparison = name(for: $0).localizedStandardCompare(name(for: $1))
            return comparison == .orderedSame ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
        }
    }

    func move(_ id: UUID, by distance: Int) {
        var ids = machines.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + distance) else { return }
        ids.insert(ids.remove(at: index), at: index + distance)
        order = ids.map(\.uuidString)
        defaults.set(order, forKey: "machineOrder")
        didChange?()
    }

    var selected: Machine? { fleet.machines.first { $0.id == selectedID } }
    var favorite: Machine? { fleet.machines.first { $0.id == favoriteID } }

    func addHost(_ alias: String) -> Bool {
        guard let host = RemoteHost(alias: alias),
            !remotes.contains(where: { $0.alias.caseInsensitiveCompare(alias) == .orderedSame })
        else { return false }
        remotes.append(host)
        saveHosts()
        return true
    }

    func removeHost(_ host: RemoteHost) {
        guard remotes.contains(host) else { return }
        remotes.removeAll { $0.id == host.id }
        if favoriteID == host.id { setFavorite(nil) }
        aliases[host.id.uuidString] = nil
        defaults.set(aliases, forKey: "machineNames")
        saveHosts()
    }

    private func saveHosts() {
        defaults.set(try? JSONEncoder().encode(remotes), forKey: "remoteHosts")
        refresh()
    }

    func setFields(_ selection: Set<RowMetric>) {
        fields = selection
        defaults.set(selection.map(\.rawValue).sorted(), forKey: RowMetric.key)
        didChange?()
    }

    private func updateDisks(force: Bool = false) {
        guard visible, !sleeping, !showingSettings, showingDisks, tab == .summary,
            let machine = selected, machine.disksSupported == true,
            fleet.condition(of: machine, at: .now) == .live
        else {
            disks.follow(nil)
            return
        }
        disks.follow(machine.id, force: force)
    }

    private func updateProcesses(force: Bool = false) {
        guard visible, !sleeping, !showingSettings, tab == .processes, let machine = selected,
            machine.processesSupported == true, fleet.condition(of: machine, at: .now) == .live
        else {
            processes.follow(nil)
            return
        }
        processes.follow(machine.id, force: force)
    }

    func name(for machine: Machine) -> String {
        aliases[machine.id.uuidString] ?? machine.name
    }

    func rename(_ machine: Machine, to text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        aliases[machine.id.uuidString] = cleaned.isEmpty || cleaned == machine.name ? nil : String(cleaned.prefix(64))
        defaults.set(aliases, forKey: "machineNames")
        didChange?()
    }

    func toggleFavorite(_ machine: Machine) {
        setFavorite(favoriteID == machine.id ? nil : machine.id)
    }

    private func setFavorite(_ id: UUID?) {
        favoriteID = id
        defaults.set(id?.uuidString, forKey: "favoriteID")
        didChange?()
    }

    func show(_ visible: Bool) {
        self.visible = visible
        if !visible {
            selectedID = nil
            showingSettings = false
            showingHosts = false
            keepOpen = false
        }
        schedule(refreshImmediately: visible)
    }

    func sleep(_ sleeping: Bool) {
        self.sleeping = sleeping
        if sleeping {
            processes.follow(nil)
            disks.follow(nil)
        }
        schedule(refreshImmediately: !sleeping)
    }

    func refresh() {
        updateProcesses(force: true)
        updateDisks(force: true)
        schedule(refreshImmediately: true)
    }

    func speedTestWait(for machine: Machine, at now: Date) -> Int {
        let elapsed = max(0, now.timeIntervalSince(fleet.receivedAt ?? now))
        let remaining = (machine.network?.speedTestCooldownSeconds ?? 0) - Int(elapsed)
        return max(remaining, tests[machine.id]?.remaining(at: now) ?? 0)
    }

    /// The explicit action is independent of panel refreshes and is never retried.
    func runSpeedTest(for id: UUID) async {
        var state = tests[id] ?? SpeedTestState()
        guard visible, !sleeping, selectedID == id, let machine = selected,
            let network = fleet.sample(for: machine, at: .now)?.network,
            network.speedTestSupported, !network.speedTestRunning,
            state.phase != .measuring, speedTestWait(for: machine, at: .now) == 0
        else { return }
        state.started = .now
        state.result = state.latest(network.lastSpeedTest)
        state.phase = .measuring
        tests[id] = state
        do {
            state.result = try await speedTest(id)
            state.phase = .idle
        } catch let issue as SpeedTestIssue {
            state.phase = .failed(issue.message)
        } catch AgentError.forbidden {
            state.phase = .failed("Configura un servidor de pruebas en el agente de este equipo.")
        } catch AgentError.rateLimited {
            state.phase = .failed("Ya se ha pedido una prueba en el último minuto.")
        } catch let error as AgentError where error == .setup {
            state.phase = .failed(error.message)
        } catch {
            // A lost reply can still be followed by a successful heartbeat.
            state.phase = .checking
        }
        if let current = fleet.machines.first(where: { $0.id == id }) {
            if let network = current.network { state.reconcile(network, at: .now) }
            tests[id] = state
        }
    }

    // One serial stream, with cancellation on close, wake, or manual refresh.
    // The closed popover needs no network activity unless CPU is pinned.
    private func schedule(refreshImmediately: Bool) {
        pollTask?.cancel()
        pollTask = nil
        refreshing = false
        guard !sleeping, visible || favoriteID != nil else {
            Task { [client] in await client.close() }
            return
        }
        pollTask = Task { [weak self] in
            var refresh = refreshImmediately
            while !Task.isCancelled, let self {
                guard self.visible || self.favoriteID != nil else { return }
                if !refresh {
                    let delay = self.fleet.error?.retryDelay ?? (self.visible ? 5 : 10)
                    do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(200)) } catch { return }
                }
                refresh = false
                await self.fetch()
            }
        }
    }

    private func fetch() async {
        refreshing = true
        do {
            let snapshot = try await load(remotes)
            guard !Task.isCancelled else { return }
            fleet.receive(snapshot, at: .now)
            if !tests.isEmpty {
                var updated: [UUID: SpeedTestState] = [:]
                for machine in snapshot.machines {
                    guard var state = tests[machine.id] else { continue }
                    if let network = machine.network { state.reconcile(network, at: .now) }
                    updated[machine.id] = state
                }
                tests = updated
            }
            if let selectedID, !snapshot.machines.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
            if favoriteID != nil, favorite == nil { setFavorite(nil) }
        } catch {
            guard !Task.isCancelled else { return }
            fleet.fail(error as? AgentError ?? .network)
        }
        updateProcesses()
        updateDisks()
        refreshing = false
        didChange?()
    }
}
