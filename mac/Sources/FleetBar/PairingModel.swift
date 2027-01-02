import Combine
import FleetCore
import Foundation

/// One attempt to authorize a phone. Nothing changes on any host until the
/// person has seen the phone's name and chosen the machines.
@MainActor final class PairingModel: ObservableObject {
    struct Target: Identifiable, Equatable {
        let id: UUID
        let name: String
        /// Nil for this Mac.
        let alias: String?
    }

    struct Failure: Equatable, Identifiable {
        let name: String
        let reason: String
        var id: String { name }
    }

    enum State: Equatable {
        case idle, preparing
        case code(PairingInvitation)
        case confirm(PairingPhone)
        case authorizing(PairingPhone)
        case done(added: [String], failures: [Failure])
        case failed(String)
    }

    typealias Authorize = @Sendable (PairingPhone, Target, _ localAddress: String) async throws -> PairedHost

    static let lifetime: TimeInterval = 120

    @Published private(set) var state: State = .idle { didSet { didChange?() } }
    @Published private(set) var targets: [Target] = []
    @Published var selection: Set<UUID> = []
    @Published private(set) var expires = Date.distantPast
    var didChange: (() -> Void)?

    private let authorize: Authorize
    private let localAccess: @Sendable () async -> Bool
    private var server: PairingServer?
    private var listening: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var localAddress = ""

    /// The popover must not close by itself while the person looks at the phone.
    var active: Bool {
        switch state {
        case .preparing, .code, .confirm, .authorizing: true
        case .idle, .done, .failed: false
        }
    }

    init(
        localAccess: @escaping @Sendable () async -> Bool = { await PhoneAccess.thisMacAcceptsSSH() },
        authorize: @escaping Authorize = { phone, target, address in
            let access = PhoneAccess(phone)
            guard let alias = target.alias else { return try await access.authorizeThisMac(address: address) }
            return try await access.authorize(alias: alias)
        }
    ) {
        self.localAccess = localAccess
        self.authorize = authorize
    }

    func start(targets all: [Target]) {
        if case .authorizing = state { return }
        cancel()
        state = .preparing
        let server = PairingServer()
        self.server = server
        listening = Task { [weak self, localAccess] in
            let local = await localAccess()
            guard !Task.isCancelled, let self else { return }
            targets = all.filter { $0.alias != nil || local }
            // This Mac gains a new way in, so that one is never preselected.
            selection = Set(targets.filter { $0.alias != nil }.map(\.id))
            guard !targets.isEmpty else {
                fail("Añade primero algún equipo por SSH.")
                return
            }
            server.start()
            for await event in server.events {
                guard !Task.isCancelled else { return }
                receive(event)
            }
        }
    }

    private func receive(_ event: PairingServer.Event) {
        switch event {
        case .ready(let invitation):
            state = .code(invitation)
            expire()
        case .phone(let phone, let address):
            localAddress = address
            state = .confirm(phone)
            expire()
        case .disconnected:
            switch state {
            case .preparing: fail("El Mac no está conectado a ninguna red que pueda usar el móvil.")
            case .code, .confirm: fail("El móvil se ha desconectado. Muestra otro código para repetirlo.")
            default: break
            }
        }
    }

    private func expire() {
        deadline?.cancel()
        expires = .now.addingTimeInterval(Self.lifetime)
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.lifetime)) } catch { return }
            self?.fail("El código ha caducado.")
        }
    }

    func confirm() async {
        guard case .confirm(let phone) = state, let server, !selection.isEmpty else { return }
        deadline?.cancel()
        state = .authorizing(phone)
        let chosen = targets.filter { selection.contains($0.id) }
        let results = await withTaskGroup(of: (UUID, Result<PairedHost, Error>).self) { group in
            for target in chosen {
                group.addTask { [authorize, localAddress] in
                    do {
                        var host = try await authorize(phone, target, localAddress)
                        host.name = target.name
                        return (target.id, .success(host))
                    } catch { return (target.id, .failure(error)) }
                }
            }
            var results: [UUID: Result<PairedHost, Error>] = [:]
            for await (id, result) in group { results[id] = result }
            return results
        }
        var hosts: [PairedHost] = []
        var failures: [Failure] = []
        for target in chosen {
            switch results[target.id] {
            case .success(let host)?: hosts.append(host)
            case .failure(let error)?:
                let issue = error as? PhoneAccessIssue ?? .connection
                failures.append(Failure(name: target.name, reason: issue.message))
            case nil: break
            }
        }
        do {
            try await server.reply(PairingReply(hosts: hosts, failed: failures.map(\.name)))
            finish(.done(added: hosts.map(\.name), failures: failures))
        } catch {
            finish(.failed("El móvil se desconectó antes de recibir los equipos. Repítelo: no se duplicará nada."))
        }
    }

    func deny() {
        guard case .confirm = state, let server else { return }
        self.server = nil
        Task { try? await server.reply(PairingReply(denied: true)) }
        finish(.idle)
    }

    /// An authorization in progress runs to the end, so the phone learns the result.
    func cancel() {
        if case .authorizing = state { return }
        finish(.idle)
    }

    private func fail(_ message: String) { finish(.failed(message)) }

    private func finish(_ next: State) {
        deadline?.cancel()
        listening?.cancel()
        server?.cancel()
        (deadline, listening, server) = (nil, nil, nil)
        if state != next { state = next }
    }
}
