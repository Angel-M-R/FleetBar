import CryptoKit
import Foundation
import Network
import Testing

@testable import FleetCore

// The mobile app checks the same bytes in app/test/pairing_test.dart.
private let vector = "BwcHBwcHBwcHBwcHdEjIPQJq9c7k0NAz9jiYudy4VFbcnevbPYDTWix0Agh2"
private let vectorKey = SymmetricKey(data: Data(0..<32))
private let publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEI3OkcubSDdNtu0XsD02zX0Ddf+3DRaZ4F0dzNEna/o"

private func phone(_ name: String = "Pixel", key: String = publicKey + " FleetBar") throws -> PairingPhone {
    try PairingPhone(JSONSerialization.data(withJSONObject: ["name": name, "key": key]))
}

@Test func messagesMatchTheMobileAppAndCannotBeReflected() throws {
    let data = try #require(Data(base64Encoded: vector))
    let message = try PairingMessage.open(data, from: .phone, with: vectorKey)
    #expect(String(decoding: message, as: UTF8.self) == #"{"name":"Móvil"}"#)
    #expect(throws: (any Error).self) { try PairingMessage.open(data, from: .mac, with: vectorKey) }
    #expect(throws: (any Error).self) {
        try PairingMessage.open(data, from: .phone, with: SymmetricKey(size: .bits256))
    }
    let invitation = PairingInvitation(addresses: ["100.64.0.1", "192.168.1.2"], port: 50123, secret: vectorKey)
    #expect(
        invitation.text == "FLEETBAR1 50123 AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8 100.64.0.1 192.168.1.2")
}

@Test func onlyAPlainEd25519KeyIsAccepted() throws {
    #expect(
        try phone().authorizedKey
            == #"restrict,command="exec \"$HOME/.local/bin/fleetbar-agent\" stdio" \#(publicKey) FleetBar"#)
    // The comment is ignored, whatever it contains.
    #expect(try phone(key: publicKey + " ' ; touch /tmp/x\n").authorizedKey == phone().authorizedKey)
    for key in [
        "", "ssh-ed25519", "ssh-rsa AAAA", "command=\"sh\" " + publicKey, publicKey + "AAAA", "ssh-ed25519 AAAA",
        publicKey.replacingOccurrences(of: "IEI3", with: "'; #"),
    ] {
        #expect(throws: (any Error).self) { try phone(key: key) }
    }
    #expect(try phone(" S24\u{202E}\n Ultra ").name == "S24 Ultra")
    #expect(try phone("\n").name == "Móvil")
    #expect(try phone(String(repeating: "x", count: 500)).name.count == 40)
}

@Test func destinationsComeFromOpenSSHAndMustBeReachableWithoutThisMac() throws {
    let found = try PhoneAccess.destination("host nas\nuser ana\nhostname nas.tail1.ts.net\nport 2222\n")
    #expect(found == ("nas.tail1.ts.net", 2222, "ana"))
    #expect(try PhoneAccess.destination("user ana\nhostname localhost\nport 22").address == "127.0.0.1")
    #expect(try PhoneAccess.destination("user ana\nhostname fd00::1\nport 22").address == "fd00::1")
    #expect(throws: PhoneAccessIssue.proxy) {
        try PhoneAccess.destination("user ana\nhostname nas.lan\nport 22\nproxyjump bastion")
    }
    #expect(throws: PhoneAccessIssue.connection) { try PhoneAccess.destination("hostname nas.lan\nport 22") }
}

@Test func fingerprintsFollowThePhonePreferenceWithoutDuplicates() {
    let blob = publicKey.split(separator: " ")[1]
    let digest = Data(SHA256.hash(data: Data(base64Encoded: String(blob))!)).base64EncodedString()
        .replacingOccurrences(of: "=", with: "")
    let found = PhoneAccess.fingerprints(
        output: "noise from a profile\nfleetbar-host-key ssh-rsa AAAA root@nas\nfleetbar-host-key \(publicKey) root\n",
        log:
            "debug1: Server host key: ecdsa-sha2-nistp256 SHA256:abc\r\ndebug1: Server host key: ssh-ed25519 SHA256:\(digest)\r\n"
    )
    #expect(found.count == 3)
    #expect(found[0] == "SHA256:\(digest)")
    #expect(found[1] == "SHA256:abc")
}

@Test func theKeyIsInstalledOnceAndOnlyWhereTheAgentIs() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let access = PhoneAccess(try phone())
    func install() async throws -> Int32 {
        try await PhoneAccess.run(
            URL(fileURLWithPath: "/bin/sh"), ["-s"], input: access.script, timeout: 10,
            environment: ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        ).status
    }
    #expect(try await install() == 3)
    #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".ssh").path))

    let bin = home.appending(path: ".local/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
        at: bin.appending(path: "fleetbar-agent"), withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
    let file = home.appending(path: ".ssh/authorized_keys")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    // The last line has no terminator.
    try Data("ssh-ed25519 AAAA existing".utf8).write(to: file)
    #expect(try await install() == 0)
    #expect(try await install() == 0)
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lines == ["ssh-ed25519 AAAA existing", access.phone.authorizedKey])
}

@Test func commandsThatHangAreStopped() async throws {
    let started = ContinuousClock.now
    let result = try await PhoneAccess.run(
        URL(fileURLWithPath: "/bin/sleep"), ["20"], timeout: 0.2)
    #expect(result.status == -1)
    #expect(ContinuousClock.now - started < .seconds(5))
}

private func connect(_ port: UInt16) -> NWConnection {
    let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    connection.start(queue: .global())
    return connection
}

private func read(_ connection: NWConnection, _ count: Int) async -> Data? {
    await withCheckedContinuation { done in
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
            done.resume(returning: data)
        }
    }
}

@Test(.timeLimit(.minutes(1))) func oneCodeServesOnePhone() async throws {
    let server = PairingServer()
    server.start(addresses: ["127.0.0.1"])
    var events = server.events.makeAsyncIterator()
    guard case .ready(let invitation)? = await events.next() else {
        Issue.record("The server did not start")
        return
    }
    // Neither noise nor a phone without the secret uses up the code.
    let body = try JSONSerialization.data(withJSONObject: ["name": "Pixel", "key": publicKey])
    let noise = connect(invitation.port)
    noise.send(content: Data("GET / HTTP/1.1\r\n\r\n".utf8), completion: .idempotent)
    #expect(await read(noise, 1) == nil)
    let stranger = connect(invitation.port)
    stranger.send(
        content: PairingMessage.frame(
            try PairingMessage.seal(body, from: .phone, with: SymmetricKey(size: .bits256))), completion: .idempotent)
    #expect(await read(stranger, 1) == nil)

    let connection = connect(invitation.port)
    connection.send(
        content: PairingMessage.frame(try PairingMessage.seal(body, from: .phone, with: invitation.secret)),
        completion: .idempotent)
    guard case .phone(let phone, let address)? = await events.next() else {
        Issue.record("The phone was not recognized")
        return
    }
    #expect((phone.name, address) == ("Pixel", "127.0.0.1"))

    let host = PairedHost(name: "NAS", address: "nas.lan", port: 22, user: "ana", fingerprints: ["SHA256:x"])
    try await server.reply(PairingReply(hosts: [host], failed: ["VPS"]))
    let header = try #require(await read(connection, 4))
    let sealed = try #require(await read(connection, header.reduce(0) { $0 << 8 | Int($1) }))
    let reply = try PairingMessage.open(sealed, from: .mac, with: invitation.secret)
    let json = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    #expect((json["hosts"] as? [[String: Any]])?.first?["address"] as? String == "nas.lan")
    #expect(json["failed"] as? [String] == ["VPS"])
    await #expect(throws: AgentError.network) { try await server.reply(PairingReply()) }
}

@Test(.timeLimit(.minutes(1))) func aPhoneThatLeavesIsReported() async throws {
    let server = PairingServer()
    server.start(addresses: ["127.0.0.1"])
    var events = server.events.makeAsyncIterator()
    guard case .ready(let invitation)? = await events.next() else { return }
    let connection = connect(invitation.port)
    let body = try JSONSerialization.data(withJSONObject: ["name": "Pixel", "key": publicKey])
    connection.send(
        content: PairingMessage.frame(try PairingMessage.seal(body, from: .phone, with: invitation.secret)),
        completion: .contentProcessed { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { connection.cancel() }
        })
    guard case .phone? = await events.next(), case .disconnected? = await events.next() else {
        Issue.record("The disconnection was not noticed")
        return
    }
    await #expect(throws: AgentError.network) { try await server.reply(PairingReply()) }
}

private let liveCode = ProcessInfo.processInfo.environment["FLEETBAR_PAIRING_CODE_FILE"]

/// See "Test the pairing" in docs/development.md.
@Test(.enabled(if: liveCode != nil), .timeLimit(.minutes(2)))
func realPhoneIsAuthorizedOnTheFixture() async throws {
    let config = try #require(ProcessInfo.processInfo.environment["FLEETBAR_SSH_TEST_CONFIG"])
    let server = PairingServer()
    server.start()
    for await event in server.events {
        switch event {
        case .ready(let invitation):
            try Data(invitation.text.utf8).write(to: URL(fileURLWithPath: try #require(liveCode)))
        case .phone(let phone, _):
            var host = try await PhoneAccess(phone).authorize(alias: "fixture", options: ["-F", config])
            host.name = "Fixture"
            try await server.reply(PairingReply(hosts: [host]))
            return
        case .disconnected:
            Issue.record("No phone")
            return
        }
    }
}
