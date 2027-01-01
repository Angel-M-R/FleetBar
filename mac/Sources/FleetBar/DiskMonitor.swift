import Combine
import FleetCore
import Foundation

/// Reuse the panel refresh cycle. Only the expanded, live machine needs a disk scan.
@MainActor final class DiskMonitor: ObservableObject {
    typealias Reader = @Sendable (UUID) async throws -> DiskInventory
    enum State: Equatable {
        case idle, loading
        case ready(DiskInventory)
        case failed
    }

    @Published private(set) var state: State = .idle
    private let read: Reader
    private var target: UUID?
    private var request: Task<Void, Never>?
    private var nextRead: ContinuousClock.Instant?

    init(read: @escaping Reader) { self.read = read }

    func follow(_ id: UUID?, force: Bool = false) {
        if id != target {
            request?.cancel()
            request = nil
            target = id
            state = .idle
            nextRead = nil
        }
        guard let id, request == nil else { return }
        if !force, let nextRead, .now < nextRead { return }
        nextRead = .now.advanced(by: .seconds(14))
        if state == .idle || state == .failed { state = .loading }
        request = Task { [weak self, read] in
            guard !Task.isCancelled else { return }
            let result: State
            do { result = .ready(try await read(id)) } catch { result = .failed }
            guard !Task.isCancelled, let self, self.target == id else { return }
            self.request = nil
            self.state = result
        }
    }
}
