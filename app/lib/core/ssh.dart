import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;

import 'host.dart';
import 'session.dart';

const _command = r'exec "$HOME/.local/bin/fleetbar-agent" stdio';
const _timeout = Duration(seconds: 8);

// A host can have several keys and the offer decides which one it presents.
// Pin the order so a library update does not look like a changed identity.
const _algorithms = SSHAlgorithms(
  hostkey: [
    SSHHostkeyType.ed25519,
    SSHHostkeyType.ecdsa256,
    SSHHostkeyType.ecdsa384,
    SSHHostkeyType.ecdsa521,
    SSHHostkeyType.rsaSha512,
    SSHHostkeyType.rsaSha256,
  ],
);

/// This phone's own Ed25519 key. The private half never leaves secure storage.
class PhoneKey {
  PhoneKey._(this._pair);

  factory PhoneKey.generate() {
    final key = ed25519.SigningKey.generate();
    return PhoneKey._(
      OpenSSHEd25519KeyPair(
        Uint8List.fromList(key.verifyKey.asTypedList),
        Uint8List.fromList(key.asTypedList),
        'FleetBar',
      ),
    );
  }

  factory PhoneKey.fromPem(String pem) => PhoneKey._(SSHKeyPair.fromPem(pem).single);

  final SSHKeyPair _pair;

  String toPem() => _pair.toPem();

  String get publicKey => '${_pair.type} ${base64.encode(_pair.toPublicKey().encode())} FleetBar';

  /// Even if the phone is compromised, the host only runs the agent for this
  /// key: no shell, no forwarding, no other command.
  String get authorizedKey => 'restrict,command="exec \\"\$HOME/.local/bin/fleetbar-agent\\" stdio" $publicKey';

  /// The leading newline protects a file whose last line is not terminated.
  String get installCommand =>
      "umask 077; mkdir -p ~/.ssh && printf '\\n%s\\n' '$authorizedKey' >> ~/.ssh/authorized_keys";
}

Future<SSHSocket> _connect(Host host) async {
  try {
    return await SSHSocket.connect(host.address, host.port, timeout: _timeout);
  } catch (_) {
    throw AgentError.unreachable;
  }
}

/// Reads the host's fingerprint and hangs up before sending any credentials.
Future<String> readFingerprint(Host host) async {
  String? found;
  final client = SSHClient(
    await _connect(host),
    username: host.user,
    algorithms: _algorithms,
    handshakeTimeout: _timeout,
    onVerifyHostKey: (_, fingerprint) {
      found = utf8.decode(fingerprint);
      return false;
    },
  );
  try {
    await client.authenticated;
  } catch (_) {
    // Expected: this probe always rejects the key.
  } finally {
    client.close();
  }
  return found ?? (throw AgentError.unreachable);
}

/// Public key authentication only, and only after the identity matches.
Future<AgentChannel> openAgent(Host host, PhoneKey key) async {
  final trusted = host.fingerprint;
  if (trusted == null) throw AgentError.unverified;
  var changed = false;
  final client = SSHClient(
    await _connect(host),
    username: host.user,
    algorithms: _algorithms,
    identities: [key._pair],
    preferredAuthMethods: const [SSHAuthMethod.publicKey],
    handshakeTimeout: _timeout,
    authTimeout: _timeout,
    onVerifyHostKey: (_, fingerprint) {
      changed = utf8.decode(fingerprint) != trusted;
      return !changed;
    },
  );
  client.done.ignore();
  try {
    return _SshChannel(client, await client.execute(_command).timeout(_timeout * 2));
  } catch (error) {
    client.close();
    if (changed) throw AgentError.identityChanged;
    throw error is SSHAuthError ? AgentError.unauthorized : AgentError.network;
  }
}

class _SshChannel implements AgentChannel {
  _SshChannel(this._client, this._session) {
    _session.stderr.listen((_) {}, onError: (_) {});
  }

  final SSHClient _client;
  final SSHSession _session;

  @override
  Stream<List<int>> get output => _session.stdout;

  @override
  Future<int?> get exitCode async {
    await _session.done;
    return _session.exitCode;
  }

  @override
  void write(List<int> data) => _session.write(Uint8List.fromList(data));

  @override
  void close() {
    _session.close();
    _client.close();
  }
}
