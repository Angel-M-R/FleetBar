import Combine
import FleetCore
import Foundation

/// One optional request per visible refresh. Never start a second polling loop.
@MainActor
final class ProcessMonitor: ObservableObject {
    typealias Reader = @Sendable (UUID) async throws -> ProcessSnapshot
    typealias Ender = @Sendable (UUID, ProcessReading) async throws -> Void
    enum State: Equatable {
        case idle, loading
        case ready(ProcessSnapshot)
        case failed(AgentError)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var paused = false
    /// Waiting for the person to confirm. Nothing is sent before that.
    @Published private(set) var confirming: ProcessReading?
    @Published private(set) var ending = false
    @Published private(set) var notice: String?
    private let read: Reader
    private let end: Ender
    private var machineID: UUID?
    /// Tells apart two visits to the same machine.
    private var visit = 0
    private var request: Task<Void, Never>?
    private var nextRead: ContinuousClock.Instant?

    init(read: @escaping Reader, end: @escaping Ender = { _, _ in throw AgentError.forbidden }) {
        self.read = read
        self.end = end
    }

    func follow(_ target: UUID?, force: Bool = false) {
        if target != machineID {
            request?.cancel()
            request = nil
            nextRead = nil
            machineID = target
            visit += 1
            state = .idle
            paused = false
            confirming = nil
            ending = false
            notice = nil
        }
        guard let id = target, !paused, request == nil else { return }
        if let nextRead, .now < nextRead {
            if !force || state == .failed(.rateLimited) { return }
        }
        // Opening the tab can coincide with a periodic heartbeat.
        nextRead = .now.advanced(by: .seconds(4))
        switch state {
        case .idle, .failed: state = .loading
        case .ready, .loading: break
        }
        request = Task { [weak self, read] in
            guard !Task.isCancelled else { return }
            do {
                let result = try await read(id)
                guard !Task.isCancelled, let self, machineID == id else { return }
                guard result.machineId == id else { throw AgentError.invalidResponse }
                state = .ready(result)
            } catch {
                guard !Task.isCancelled, let self, machineID == id else { return }
                let issue = error as? AgentError ?? .network
                state = .failed(issue)
                nextRead = .now.advanced(by: .seconds(issue.retryDelay))
            }
            self?.request = nil
        }
    }

    func ask(toEnd process: ProcessReading?) {
        guard !ending, process?.canEnd != false else { return }
        confirming = process
        if process != nil { notice = nil }
    }

    func confirm() async {
        guard let id = machineID, let process = confirming, !ending else { return }
        ending = true
        let current = visit
        let outcome: String
        do {
            try await end(id, process)
            outcome =
                process.endRequested
                ? "Se ha forzado el cierre de \(process.name)." : "Se ha pedido a \(process.name) que termine."
        } catch let issue as ProcessIssue {
            outcome = issue.message
        } catch {
            outcome = "No se pudo confirmar el cierre. Comprueba la lista."
        }
        guard visit == current else { return }
        confirming = nil
        notice = outcome
        // Give it a moment to quit, then show what is left. Until then the
        // list is stale and must not accept another request.
        try? await Task.sleep(for: .milliseconds(600))
        guard visit == current else { return }
        paused = false
        follow(id, force: true)
        await request?.value
        guard visit == current else { return }
        ending = false
    }

    func togglePause() {
        guard case .ready = state else { return }
        paused.toggle()
        if paused {
            request?.cancel()
            request = nil
        } else {
            follow(machineID, force: true)
        }
    }
}
