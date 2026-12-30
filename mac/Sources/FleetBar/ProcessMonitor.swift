import Combine
import FleetCore
import Foundation

/// One optional request per visible refresh. Never start a second polling loop.
@MainActor
final class ProcessMonitor: ObservableObject {
    typealias Reader = @Sendable (UUID) async throws -> ProcessSnapshot
    enum State: Equatable {
        case idle, loading
        case ready(ProcessSnapshot)
        case failed(AgentError)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var paused = false
    private let read: Reader
    private var machineID: UUID?
    private var request: Task<Void, Never>?
    private var nextRead: ContinuousClock.Instant?

    init(read: @escaping Reader) { self.read = read }

    func follow(_ target: UUID?, force: Bool = false) {
        if target != machineID {
            request?.cancel()
            request = nil
            nextRead = nil
            machineID = target
            state = .idle
            paused = false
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
