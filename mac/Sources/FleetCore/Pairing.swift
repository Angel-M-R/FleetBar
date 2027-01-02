import CryptoKit
import Darwin
import Foundation
import Network

/// What the QR code contains. Whoever reads it can ask to pair once, before it expires.
/// The secret never travels: it encrypts and authenticates both messages.
public struct PairingInvitation: Sendable, Equatable {
    public let addresses: [String]
    public let port: UInt16
    let secret: SymmetricKey

    public var text: String {
        let key = secret.withUnsafeBytes { Data($0) }.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "FLEETBAR1 \(port) \(key) \(addresses.joined(separator: " "))"
    }

    /// The message of a phone that has read this code. Only used by the tests.
    package func request(name: String) throws -> Data {
        let key =
            "ssh-ed25519 "
            + (Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32]) + Data(count: 32))
            .base64EncodedString()
        let body = try JSONEncoder().encode(["name": name, "key": key])
        return PairingMessage.frame(try PairingMessage.seal(body, from: .phone, with: secret))
    }

    public static func == (a: Self, b: Self) -> Bool { a.text == b.text }

    /// Tailscale first, since it works from any network.
    static func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [(rank: Int, address: String)] = []
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let socket = entry.ifa_addr, socket.pointee.sa_family == AF_INET,
                entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(
                    socket, socklen_t(socket.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
                    == 0
            else { continue }
            let address = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            let name = String(cString: entry.ifa_name)
            let parts = address.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4, !(parts[0] == 169 && parts[1] == 254) else { continue }
            if parts[0] == 100 && (64...127).contains(parts[1]) {
                found.append((0, address))
            } else if name.hasPrefix("en") {
                found.append((1, address))
            }
        }
        return found.sorted { $0.rank < $1.rank }.prefix(4).map(\.address)
    }
}

enum PairingMessage {
    enum Sender: String {
        case phone, mac
    }

    static let limit = 65_536

    // The sender is authenticated too, so a message cannot be sent back to its author.
    private static func context(_ sender: Sender) -> Data { Data("FleetBar pairing 1 \(sender.rawValue)".utf8) }

    static func seal(_ message: Data, from sender: Sender, with key: SymmetricKey) throws -> Data {
        guard let sealed = try AES.GCM.seal(message, using: key, authenticating: context(sender)).combined
        else { throw AgentError.invalidResponse }
        return sealed
    }

    static func open(_ data: Data, from sender: Sender, with key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context(sender))
    }

    static func frame(_ data: Data) -> Data {
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
    }
}

/// The phone only provides a name and a public key. The Mac writes the
/// restrictions itself and never runs or stores any other text from the phone.
public struct PairingPhone: Sendable, Equatable {
    public let name: String
    let key: String

    private struct Body: Decodable {
        let name: String
        let key: String
    }

    init(_ data: Data) throws {
        let body = try JSONDecoder().decode(Body.self, from: data)
        let parts = body.key.split(separator: " ", omittingEmptySubsequences: false)
        let type = Data([0, 0, 0, 11]) + Data("ssh-ed25519".utf8) + Data([0, 0, 0, 32])
        guard parts.count >= 2, parts[0] == "ssh-ed25519", let blob = Data(base64Encoded: String(parts[1])),
            blob.count == type.count + 32, blob.starts(with: type)
        else { throw AgentError.invalidResponse }
        key = blob.base64EncodedString()
        let visible = String(
            String.UnicodeScalarView(
                body.name.unicodeScalars.filter {
                    ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
                })
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        name = visible.isEmpty ? "Móvil" : String(visible.prefix(40))
    }

    /// Same line as the one the phone shows for a manual setup.
    var authorizedKey: String {
        #"restrict,command="exec \"$HOME/.local/bin/fleetbar-agent\" stdio" ssh-ed25519 \#(key) FleetBar"#
    }
}

public struct PairedHost: Codable, Sendable, Equatable {
    public var name: String
    public let address: String
    public let port: Int
    public let user: String
    /// Every identity that the host may present, in the order that the phone prefers.
    public let fingerprints: [String]

    public init(name: String, address: String, port: Int, user: String, fingerprints: [String]) {
        self.name = name
        self.address = address
        self.port = port
        self.user = user
        self.fingerprints = fingerprints
    }
}

public struct PairingReply: Encodable, Sendable {
    public var denied = false
    public var hosts: [PairedHost] = []
    public var failed: [String] = []

    public init(denied: Bool = false, hosts: [PairedHost] = [], failed: [String] = []) {
        self.denied = denied
        self.hosts = hosts
        self.failed = failed
    }
}

/// Listens for a single phone. All state is confined to its queue.
public final class PairingServer: @unchecked Sendable {
    public enum Event: Sendable {
        case ready(PairingInvitation)
        /// The address is the one of this Mac that the phone could reach.
        case phone(PairingPhone, reachedAt: String)
        case disconnected
    }

    public let events: AsyncStream<Event>
    private let output: AsyncStream<Event>.Continuation
    private let queue = DispatchQueue(label: "FleetBar.pairing")
    private let secret = SymmetricKey(size: .bits256)
    private var listener: NWListener?
    private var candidates: [ObjectIdentifier: NWConnection] = [:]
    private var phone: NWConnection?

    public init() { (events, output) = AsyncStream.makeStream() }

    public func start() { start(addresses: PairingInvitation.localAddresses()) }

    func start(addresses: [String]) {
        queue.async { [self] in
            guard listener == nil, !addresses.isEmpty, let listener = try? NWListener(using: .tcp) else {
                fail()
                return
            }
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    guard let port = self.listener?.port?.rawValue else { return }
                    self.output.yield(
                        .ready(PairingInvitation(addresses: addresses, port: port, secret: self.secret)))
                case .failed: self.fail()
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener.start(queue: queue)
        }
    }

    private func accept(_ connection: NWConnection) {
        guard phone == nil, listener != nil, candidates.count < 8 else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        candidates[id] = connection
        connection.start(queue: queue)
        // A scanner that connects and waits must not take a place forever.
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.drop(id) }
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            guard let self, let header, header.count == 4 else {
                self?.drop(id)
                return
            }
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard (1...4096).contains(length) else {
                self.drop(id)
                return
            }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                guard let self, self.phone == nil, self.candidates[id] != nil, let body, body.count == length,
                    let message = try? PairingMessage.open(body, from: .phone, with: self.secret),
                    let phone = try? PairingPhone(message),
                    case .hostPort(let local, _)? = connection.currentPath?.localEndpoint
                else {
                    self?.drop(id)
                    return
                }
                self.claim(connection, id, phone, "\(local)".prefix { $0 != "%" }.description)
            }
        }
    }

    // The code is used up as soon as one phone proves that it has read it.
    private func claim(_ connection: NWConnection, _ id: ObjectIdentifier, _ details: PairingPhone, _ local: String) {
        phone = connection
        candidates[id] = nil
        closeListener()
        output.yield(.phone(details, reachedAt: local))
        // The phone has nothing else to send, so any event here means that it left.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in
            guard let self, self.phone === connection else { return }
            self.fail()
        }
    }

    private func drop(_ id: ObjectIdentifier) { candidates.removeValue(forKey: id)?.cancel() }

    private func closeListener() {
        listener?.cancel()
        listener = nil
        for connection in candidates.values { connection.cancel() }
        candidates.removeAll()
    }

    private func fail() {
        output.yield(.disconnected)
        close()
    }

    private func close() {
        closeListener()
        phone?.cancel()
        phone = nil
        output.finish()
    }

    public func reply(_ reply: PairingReply) async throws {
        let data = PairingMessage.frame(
            try PairingMessage.seal(JSONEncoder().encode(reply), from: .mac, with: secret))
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard let connection = phone else {
                    done.resume(throwing: AgentError.network)
                    return
                }
                phone = nil
                connection.send(
                    content: data, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { error in
                        if let error { done.resume(throwing: error) } else { done.resume() }
                        // Let the phone close first, after it has read everything.
                        self.queue.asyncAfter(deadline: .now() + 5) { connection.cancel() }
                    })
                output.finish()
            }
        }
    }

    public func cancel() { queue.async { self.close() } }
}
