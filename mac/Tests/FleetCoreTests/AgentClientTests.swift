import Foundation
import Testing

@testable import FleetCore

@Test func sshUsesOnlyASingleValidatedDestination() throws {
    for s in [
        "", "-oProxyCommand=foo", "@box", "john@host", "a b", "a:b", "a\nb", "a/b", "$(id)",
        "foo;bar", String(repeating: "x", count: 129),
    ] {
        #expect(RemoteHost(alias: s) == nil)
        #expect(throws: AgentError.setup) { try AgentCommand.ssh(s) }
    }
    let alias = "Mac-1.lab_2"
    let command = try AgentCommand.ssh(alias)
    #expect(command.program.path == "/usr/bin/ssh")
    #expect(command.arguments.suffix(3) == ["--", alias, #"exec "$HOME/.local/bin/fleetbar-agent" stdio"#])
    for option in [
        "BatchMode=yes", "StrictHostKeyChecking=yes", "ForwardAgent=no", "ForwardX11=no",
        "ClearAllForwardings=yes", "PermitLocalCommand=no", "RemoteCommand=none",
    ] {
        #expect(command.arguments.contains(option))
    }
}

private func fixture(_ script: String) -> AgentSession {
    AgentSession(
        command: AgentCommand(
            program: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "read -r request || exit 1\n" + script]))
}

@Test func sessionRejectsInvalidProtocolAndCorrelations() async {
    for line in [
        "garbage", #"{"id":2,"v":1,"result":22}"#, #"{"id":1,"v":2,"result":22}"#,
        #"{"id":1,"v":1,"result":"unreadable"}"#,
    ] {
        let session = fixture("printf '%s\\n' '\(line)'")
        await #expect(throws: AgentError.invalidResponse) {
            try await session.request(.sample, as: Int.self)
        }
        await session.close()
    }
    let large = fixture("printf '%140000s\\n' ' '")
    await #expect(throws: AgentError.invalidResponse) {
        try await large.request(.sample, as: Int.self)
    }
    await large.close()
}

@Test func timeoutResetsTheChildAndBusyPollsShareOneReply() async throws {
    let stalled = fixture("read -r more")
    await #expect(throws: AgentError.unavailable) {
        try await stalled.request(.sample, as: Int.self, timeout: .milliseconds(90))
    }
    await stalled.close()

    let session = fixture(
        #"""
        sleep 0.1
        printf '%s\n' '{"id":1,"v":1,"result":22}'
        """#)
    async let a = session.request(.sample, as: Int.self)
    async let b = session.request(.sample, as: Int.self)
    let pair = try await [a, b]
    #expect(pair == [22, 22])
    await session.close()
}

@Test func sessionPassesSpeedErrorsThrough() async {
    let session = fixture(#"printf '%s\n' '{"v":1,"id":1,"error":"uploadTooLarge"}'"#)
    await #expect(throws: SpeedTestIssue.uploadTooLarge) {
        try await session.request(.speedTest, as: SpeedTestResult.self)
    }
    await session.close()
}

@Test func canceledDiskReaderStopsOnlyItsScanAndDrainsTheLateReply() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let started = home.appending(path: "started")
    let session = fixture(
        #"""
        : > '\#(started.path)'
        read -r cancel || exit 1
        case "$cancel" in *'"op":"cancelDisks"'*) ;; *) exit 2 ;; esac
        case "$cancel" in *'"id":1'*) ;; *) exit 3 ;; esac
        read -r next || exit 1
        printf '%s\n' '{"id":1,"v":1,"result":11}' '{"id":2,"v":1,"result":22}'
        read -r sample || exit 1
        printf '%s\n' '{"id":3,"v":1,"result":33}'
        """#)
    let first = Task { try await session.request(.disks, as: Int.self, timeout: .seconds(3)) }
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !FileManager.default.fileExists(atPath: started.path) && .now < end {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(FileManager.default.fileExists(atPath: started.path))
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    let second = try await session.request(.disks, as: Int.self)
    let sample = try await session.request(.sample, as: Int.self)
    #expect(second == 22 && sample == 33)
    await session.close()
}

@Test func cancelingOneDiskReaderPreservesTheOtherReader() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let started = home.appending(path: "started")
    let session = fixture(
        #"""
        : > '\#(started.path)'
        read -r next || exit 1
        case "$next" in *'"op":"sample"'*) ;; *) exit 2 ;; esac
        printf '%s\n' '{"id":2,"v":1,"result":22}' '{"id":1,"v":1,"result":11}'
        """#)
    let original = Task { try await session.request(.disks, as: Int.self, timeout: .seconds(3)) }
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !FileManager.default.fileExists(atPath: started.path) && .now < end {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(FileManager.default.fileExists(atPath: started.path))
    let duplicate = Task { try await session.request(.disks, as: Int.self) }
    await Task.yield()
    duplicate.cancel()
    await #expect(throws: CancellationError.self) { try await duplicate.value }
    let sample = try await session.request(.sample, as: Int.self)
    let disks = try await original.value
    #expect(sample == 22 && disks == 11)
    await session.close()
}

private let binary = ProcessInfo.processInfo.environment["FLEETBAR_AGENT"]
private let sshConfig = ProcessInfo.processInfo.environment["FLEETBAR_SSH_TEST_CONFIG"]

private func isolatedHelper(_ binary: String, home: URL) -> AgentCommand {
    AgentCommand(
        program: URL(fileURLWithPath: "/usr/bin/env"),
        arguments: ["HOME=\(home.path)", binary, "stdio"])
}

@Test(.enabled(if: binary != nil))
func bundledAgentStreamsAndRecoversFromClosedSession() async throws {
    let binary = try #require(binary)
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let helper = isolatedHelper(binary, home: home)
    let client = AgentClient(command: { alias in
        if alias == "missing" {
            return AgentCommand(program: URL(fileURLWithPath: "/usr/bin/false"), arguments: [])
        }
        return helper
    })
    let host = try #require(RemoteHost(alias: "studio"))
    let missing = try #require(RemoteHost(alias: "missing"))
    let first = try await client.load(remotes: [host, missing])
    #expect(first.machines.map(\.id) == [AgentClient.localID, host.id, missing.id])
    #expect(first.machines.map(\.status) == [.online, .online, .offline])
    let local = try #require(first.machines.first)
    let cpu = try #require(local.cpu)
    #expect(cpu.cores > 0)
    #expect(cpu.logicalPercent?.count == cpu.cores)
    #expect(local.memory != nil && local.disk != nil)
    #expect(local.disksSupported == true)
    #expect(local.network?.speedTestSupported == false)
    #expect(local.network?.probedAt == nil)

    async let refresh = client.load(remotes: [host])
    async let ranking = client.topProcesses(machineID: host.id)
    async let inventory = client.listDisks(machineID: host.id)
    let (second, lists, disks) = try await (refresh, ranking, inventory)
    let mainVolume = try #require(disks.volumes.first { $0.primary })
    #expect(mainVolume.usage.capacity.totalGiB == local.disk?.totalGiB)
    #expect(second.machines.map(\.status) == [.online, .online])
    #expect(lists.machineId == host.id)
    #expect(!lists.byCpu.isEmpty && lists.byCpu.count <= 10)
    #expect(lists.byMemory.map(\.rssBytes) == lists.byMemory.map(\.rssBytes).sorted(by: >))
    await #expect(throws: AgentError.unavailable) { try await client.topProcesses(machineID: missing.id) }
    await #expect(throws: AgentError.forbidden) {
        try await client.runSpeedTest(machineID: host.id)
    }
    await client.close()
    let third = try await client.load(remotes: [])
    #expect(third.machines.map(\.status) == [.online])
    await client.close()
}

private func temporaryHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
    return home
}

// Optional end-to-end check with a disposable Linux host named "fixture".
// Its isolated SSH config must pin the host key and provide noninteractive auth.
@Test(.enabled(if: binary != nil && sshConfig != nil))
func realSSHReadsLinuxMetricsAndProcesses() async throws {
    let binary = try #require(binary)
    let config = try #require(sshConfig)
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let host = try #require(RemoteHost(alias: "fixture"))
    let client = AgentClient(command: { alias in
        guard let alias else { return isolatedHelper(binary, home: home) }
        let base = try AgentCommand.ssh(alias)
        return AgentCommand(program: base.program, arguments: ["-F", config] + base.arguments)
    })
    let snapshot = try await client.load(remotes: [host])
    #expect(snapshot.machines.map(\.os) == ["darwin", "linux"])
    let linux = try #require(snapshot.machines.last)
    #expect(linux.cpu?.logicalPercent?.isEmpty == false)
    #expect(linux.memory != nil && linux.disk != nil)
    #expect(linux.disksSupported == true)
    let inventory = try await client.listDisks(machineID: host.id)
    // The fixture's home can be on a network or virtual filesystem.
    #expect(inventory.volumes.filter { $0.primary }.count <= 1)
    #expect(inventory.volumes.allSatisfy { $0.availableGiB <= $0.usage.capacity.totalGiB })
    let list = try await client.topProcesses(machineID: host.id)
    #expect(list.machineId == host.id && !list.byMemory.isEmpty)
    await client.close()
}

@Test func endingAProcessNamesItAndReportsWhy() async throws {
    // The reply repeats the request, so the exact frame is visible here.
    let session = fixture(
        #"""
        printf '{"id":1,"v":1,"result":%s}\n' "$request"
        read -r request
        printf '%s\n' '{"id":2,"v":1,"error":"changed"}'
        """#)
    struct Echo: Decodable, Sendable {
        let op, token: String
        let pid: Int
        let force: Bool
    }
    let target = ProcessTarget(pid: 42, token: "abc", force: true)
    let sent = try await session.request(.endProcess, as: Echo.self, target: target)
    #expect(sent.op == "endProcess" && sent.pid == 42 && sent.token == "abc" && sent.force)
    await #expect(throws: ProcessIssue.changed) {
        try await session.request(.endProcess, as: Echo.self, target: target)
    }
    await session.close()

    // Readings keep the original frame, which older agents require.
    let plain = fixture(#"printf '{"id":1,"v":1,"result":"%s"}\n' "$(printf %s "$request" | tr -d '"')""#)
    let frame = try await plain.request(.processes, as: String.self)
    #expect(Set(frame.trimmingCharacters(in: ["{", "}"]).split(separator: ",")) == ["v:1", "id:1", "op:processes"])
    await plain.close()
}
