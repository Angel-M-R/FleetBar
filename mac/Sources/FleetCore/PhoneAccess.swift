import CryptoKit
import Darwin
import Foundation

public enum PhoneAccessIssue: Error, Equatable, Sendable {
    case connection, agent, proxy, identity, file

    public var message: String {
        switch self {
        case .connection: "El Mac no pudo conectarse."
        case .agent: "Falta el agente de FleetBar."
        case .proxy: "El Mac llega a través de otro equipo y el móvil no podría."
        case .identity: "No se pudo comprobar su identidad SSH."
        case .file: "No se pudo guardar la clave del móvil."
        }
    }
}

/// Authorizes a phone on a host that this Mac can already reach.
public struct PhoneAccess: Sendable {
    let phone: PairingPhone

    public init(_ phone: PairingPhone) { self.phone = phone }

    public func authorize(alias: String) async throws -> PairedHost {
        try await authorize(alias: alias, options: [])
    }

    func authorize(alias: String, options: [String]) async throws -> PairedHost {
        guard RemoteHost.valid(alias) else { throw PhoneAccessIssue.connection }
        let ssh = URL(fileURLWithPath: "/usr/bin/ssh")
        let resolved = try await Self.run(ssh, options + ["-G", "--", alias], timeout: 5)
        let destination = try Self.destination(resolved.output)
        let result = try await Self.run(
            ssh,
            options + ["-T", "-o", "LogLevel=DEBUG1"] + AgentCommand.sshOptions + ["--", alias, "exec /bin/sh -s"],
            input: script, timeout: 15)
        return try host(destination, result)
    }

    /// For this Mac, when remote login is on.
    public func authorizeThisMac(address: String) async throws -> PairedHost {
        let result = try await Self.run(URL(fileURLWithPath: "/bin/sh"), ["-s"], input: script, timeout: 15)
        return try host((address, 22, NSUserName()), result)
    }

    public static func thisMacAcceptsSSH() async -> Bool {
        await Task.detached {
            let descriptor = socket(AF_INET, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            defer { Darwin.close(descriptor) }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(22).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }.value
    }

    // The key is base64 of a fixed length, so nothing from the phone can end the quotes.
    var script: String {
        """
        set -eu
        umask 077
        test -x "$HOME/.local/bin/fleetbar-agent" || exit 3
        file="$HOME/.ssh/authorized_keys"
        line='\(phone.authorizedKey)'
        mkdir -p "$HOME/.ssh" || exit 4
        grep -qxF -- "$line" "$file" 2>/dev/null || printf '\\n%s\\n' "$line" >> "$file" || exit 4
        for key in /etc/ssh/ssh_host_*_key.pub; do
            if test -r "$key"; then sed 's/^/fleetbar-host-key /' "$key"; fi
        done

        """
    }

    private func host(
        _ destination: (address: String, port: Int, user: String),
        _ result: (status: Int32, output: String, log: String)
    ) throws -> PairedHost {
        switch result.status {
        case 0: break
        case 3: throw PhoneAccessIssue.agent
        case 4: throw PhoneAccessIssue.file
        default: throw PhoneAccessIssue.connection
        }
        let fingerprints = Self.fingerprints(output: result.output, log: result.log)
        guard !fingerprints.isEmpty else { throw PhoneAccessIssue.identity }
        return PairedHost(
            name: "", address: destination.address, port: destination.port, user: destination.user,
            fingerprints: fingerprints)
    }

    static func destination(_ configuration: String) throws -> (address: String, port: Int, user: String) {
        var values: [Substring: String] = [:]
        for line in configuration.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, values[parts[0]] == nil { values[parts[0]] = String(parts[1]) }
        }
        for key in ["proxyjump", "proxycommand"] {
            if let proxy = values[Substring(key)], proxy != "none" { throw PhoneAccessIssue.proxy }
        }
        guard let name = values["hostname"], let user = values["user"],
            let port = values["port"].flatMap({ Int($0) }), (1...65535).contains(port)
        else { throw PhoneAccessIssue.connection }
        // Short and .local names often depend on this Mac. Send the address instead.
        if !name.contains(":"), !name.contains(".") || name.hasSuffix(".local") {
            guard let address = numericAddress(name) else { throw PhoneAccessIssue.connection }
            return (address, port, user)
        }
        return (name, port, user)
    }

    private static func numericAddress(_ name: String) -> String? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard
            getnameinfo(
                first.pointee.ai_addr, first.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
                == 0
        else { return nil }
        return String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// The host lists its own keys over the connection that OpenSSH has verified.
    /// The key of that connection covers hosts that keep them somewhere else.
    static func fingerprints(output: String, log: String) -> [String] {
        var found: [(type: String, fingerprint: String)] = []
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 3, parts[0] == "fleetbar-host-key", let blob = Data(base64Encoded: String(parts[2]))
            else { continue }
            let digest = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
            found.append((String(parts[1]), "SHA256:\(digest)"))
        }
        for line in log.split(whereSeparator: \.isNewline) {
            guard let range = line.range(of: "Server host key: ") else { continue }
            let parts = line[range.upperBound...].split(separator: " ")
            if parts.count >= 2, parts[1].hasPrefix("SHA256:") { found.append((String(parts[0]), String(parts[1]))) }
        }
        let order = ["ssh-ed25519", "ecdsa", "rsa", "ssh-rsa"]
        func rank(_ type: String) -> Int { order.firstIndex { type.hasPrefix($0) } ?? order.count }
        var unique: [String] = []
        for key in found.enumerated().sorted(by: {
            (rank($0.element.type), $0.offset) < (rank($1.element.type), $1.offset)
        })
        where !unique.contains(key.element.fingerprint) {
            unique.append(key.element.fingerprint)
        }
        return Array(unique.prefix(8))
    }

    static func run(
        _ program: URL, _ arguments: [String], input: String = "", timeout: TimeInterval,
        environment: [String: String]? = nil
    ) async throws -> (status: Int32, output: String, log: String) {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
                process.executableURL = program
                process.arguments = arguments
                if let environment { process.environment = environment }
                process.standardInput = stdin
                process.standardOutput = stdout
                process.standardError = stderr
                _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                do { try process.run() } catch {
                    done.resume(throwing: PhoneAccessIssue.connection)
                    return
                }
                let deadline = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
                try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? stdin.fileHandleForWriting.close()
                nonisolated(unsafe) var log = Data()
                let reader = DispatchGroup()
                DispatchQueue.global().async(group: reader) {
                    log = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()
                }
                let output = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
                reader.wait()
                process.waitUntilExit()
                deadline.cancel()
                // A signal is not an exit code chosen by the script.
                let status = process.terminationReason == .exit ? process.terminationStatus : -1
                done.resume(
                    returning: (status, String(decoding: output, as: UTF8.self), String(decoding: log, as: UTF8.self)))
            }
        }
    }
}
