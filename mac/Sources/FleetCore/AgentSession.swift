import Darwin
import Foundation

/// A destination is either the packaged helper or a name defined in OpenSSH.
/// The label is also validated after loading preferences, before starting SSH.
public struct RemoteHost: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let alias: String

    public init?(alias: String) {
        guard Self.valid(alias) else { return nil }
        self.id = UUID()
        self.alias = alias
    }

    static func valid(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count), let first = value.utf8.first else { return false }
        func alnum(_ c: UInt8) -> Bool {
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
        }
        return alnum(first) && value.utf8.allSatisfy { alnum($0) || [45, 46, 95].contains($0) }
    }
}

struct AgentCommand: Sendable, Equatable {
    let program: URL
    let arguments: [String]

    static func ssh(_ alias: String) throws -> Self {
        guard RemoteHost.valid(alias) else { throw AgentError.setup }
        return Self(
            program: URL(fileURLWithPath: "/usr/bin/ssh"),
            arguments: [
                "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=3",
                "-o", "ConnectionAttempts=1", "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes",
                "-o", "ForwardX11=no", "-o", "ControlPath=none", "-o", "PermitLocalCommand=no",
                "-o", "RemoteCommand=none", "-o", "UpdateHostKeys=no", "--", alias,
                #"exec "$HOME/.local/bin/fleetbar-agent" stdio"#,
            ])
    }

    static var local: Self {
        Self(
            program: Bundle.main.bundleURL.appending(path: "Contents/Helpers/fleetbar-agent"),
            arguments: ["stdio"])
    }
}

enum Operation: String, Encodable, Sendable {
    case sample, processes, disks, speedTest, endProcess
    var timeout: Duration {
        switch self {
        case .sample, .endProcess: .seconds(5)
        case .processes, .disks: .seconds(8)
        case .speedTest: .seconds(27)
        }
    }
}

struct ProcessTarget: Sendable {
    let pid: Int
    let token: String
    let force: Bool
}

private struct Request: Encodable {
    let v = 1
    let id: UInt32
    let op: String
    var pid: Int?
    var token: String?
    var force: Bool?
}

private struct Header: Decodable {
    let v: Int
    let id: UInt32
    let error: String?
}

private struct Reply<Payload: Decodable>: Decodable {
    let result: Payload
}

/// One pipe per host. Request IDs allow metrics and processes to keep
/// updating during an explicit, longer speed test.
actor AgentSession {
    private struct Pending {
        let operation: Operation
        var replies: [UUID: CheckedContinuation<Data, Error>]
        let timer: Task<Void, Never>
    }

    private let command: AgentCommand
    private var child: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var stream: Task<Void, Never>?
    private var pending: [UInt32: Pending] = [:]
    // A canceled scan still has exactly one reply on the pipe. Keep only its
    // correlation ID, so a late reply cannot affect a new scan or a speed test.
    private var canceledScans: Set<UInt32> = []
    private var id: UInt32 = 0
    private var generation = 0
    private var buffer = Data()
    private var closeWhenIdle = false

    init(command: AgentCommand) { self.command = command }

    func request<T: Decodable & Sendable>(
        _ operation: Operation, as type: T.Type, timeout: Duration? = nil, target: ProcessTarget? = nil
    ) async throws -> T {
        try Task.checkCancellation()
        closeWhenIdle = false
        if child == nil { try start() }
        let reader = UUID()
        let data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, Error>) in
                if Task.isCancelled {
                    reply.resume(throwing: CancellationError())
                    return
                }
                // Reopening the popover or manually refreshing can overlap the last poll.
                // Share a read in flight instead of making the agent reject a duplicate.
                if let key = pending.first(where: { $0.value.operation == operation })?.key {
                    if operation == .speedTest {
                        reply.resume(throwing: AgentError.rateLimited)
                    } else if operation == .endProcess {
                        // Never answer for a different process.
                        reply.resume(throwing: AgentError.unavailable)
                    } else {
                        pending[key]?.replies[reader] = reply
                    }
                    return
                }
                // Bound bookkeeping even if a misbehaving peer never acknowledges cancellation.
                if operation == .disks && canceledScans.count >= 32 {
                    reply.resume(throwing: AgentError.unavailable)
                    return
                }
                repeat { id = id == .max ? 1 : id + 1 } while pending[id] != nil || canceledScans.contains(id)
                let requestID = id
                let timer = Task { [weak self] in
                    do { try await Task.sleep(for: timeout ?? operation.timeout) } catch { return }
                    await self?.expired(requestID)
                }
                pending[requestID] = Pending(operation: operation, replies: [reader: reply], timer: timer)
                send(
                    Request(
                        id: requestID, op: operation.rawValue, pid: target?.pid, token: target?.token,
                        force: target?.force))
            }
        } onCancel: {
            if operation == .disks {
                Task { await self.cancelDiskRead(reader) }
            }
        }
        if operation == .disks { try Task.checkCancellation() }
        guard let decoded = try? FleetSnapshot.decoder.decode(Reply<T>.self, from: data) else {
            throw AgentError.invalidResponse
        }
        return decoded.result
    }

    private func send(_ request: Request) {
        do {
            let frame = try JSONEncoder().encode(request) + Data([10])
            try input?.write(contentsOf: frame)
        } catch { finish(.network) }
    }

    private func cancelDiskRead(_ reader: UUID) {
        guard let key = pending.first(where: { $0.value.operation == .disks && $0.value.replies[reader] != nil })?.key,
            let reply = pending[key]?.replies.removeValue(forKey: reader)
        else { return }
        reply.resume(throwing: CancellationError())
        guard pending[key]?.replies.isEmpty == true else { return }
        pending.removeValue(forKey: key)?.timer.cancel()
        canceledScans.insert(key)
        send(Request(id: key, op: "cancelDisks"))
    }

    private func start() throws {
        guard FileManager.default.isExecutableFile(atPath: command.program.path) else { throw AgentError.setup }
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = command.program
        process.arguments = command.arguments
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // A closed channel must fail the write, never terminate the menu bar app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { throw AgentError.unavailable }
        child = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        generation &+= 1
        let token = generation
        let (chunks, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(32))
        output?.readabilityHandler = { file in
            // read(upToCount:) can block until a full buffer or EOF on macOS.
            // A long-lived pipe must deliver a shorter line immediately.
            var bytes = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(file.fileDescriptor, &bytes, bytes.count)
            if count == -1 && (errno == EINTR || errno == EAGAIN) { return }
            guard count > 0 else {
                file.readabilityHandler = nil
                continuation.finish()
                return
            }
            if case .dropped = continuation.yield(Data(bytes.prefix(count))) {
                file.readabilityHandler = nil
                continuation.finish()
            }
        }
        stream = Task { [weak self] in
            for await chunk in chunks {
                guard !Task.isCancelled else { return }
                await self?.receive(chunk, token: token)
            }
            await self?.ended(token: token)
        }
    }

    private func receive(_ chunk: Data, token: Int) {
        guard generation == token else { return }
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
            let frame = buffer[..<end]
            guard frame.count <= 131_072, let header = try? JSONDecoder().decode(Header.self, from: frame),
                header.v == 1
            else {
                finish(.invalidResponse)
                return
            }
            if canceledScans.remove(header.id) != nil {
                buffer.removeSubrange(...end)
                continue
            }
            guard let call = pending.removeValue(forKey: header.id) else {
                finish(.invalidResponse)
                return
            }
            call.timer.cancel()
            if let error = header.error {
                for reply in call.replies.values { reply.resume(throwing: AgentError.remote(error)) }
            } else {
                let copy = Data(frame)
                for reply in call.replies.values { reply.resume(returning: copy) }
            }
            buffer.removeSubrange(...end)
        }
        if buffer.count > 131_072 { finish(.invalidResponse) }
        if closeWhenIdle && pending.isEmpty { finish(.network) }
    }

    private func expired(_ request: UInt32) {
        if pending[request] != nil { finish(.unavailable) }
    }

    private func ended(token: Int) {
        if generation == token { finish(.network) }
    }

    func close() {
        // Closing a panel must not cancel an already requested measurement.
        if pending.values.contains(where: { $0.operation == .speedTest }) {
            closeWhenIdle = true
        } else {
            finish(.network)
        }
    }

    private func finish(_ error: AgentError) {
        generation &+= 1
        output?.readabilityHandler = nil
        stream?.cancel()
        stream = nil
        try? input?.close()
        // Let the last readability callback release the read handle.
        input = nil
        output = nil
        if let child, child.isRunning { child.terminate() }
        child = nil
        buffer.removeAll()
        for call in pending.values {
            call.timer.cancel()
            for reply in call.replies.values { reply.resume(throwing: error) }
        }
        pending.removeAll()
        canceledScans.removeAll()
    }
}
