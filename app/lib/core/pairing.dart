import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'host.dart';
import 'readings.dart';

enum PairingError implements Exception {
  unreachable(
    'No se puede llegar al Mac. Comprueba que los dos estén en la misma red o en Tailscale y que el código no haya caducado.',
  ),
  denied('Se ha rechazado en el Mac.'),
  closed('El Mac ha cerrado la conexión. Muestra otro código para repetirlo.'),
  invalid('La respuesta del Mac no se puede leer. Actualiza FleetBar en los dos.');

  const PairingError(this.message);
  final String message;
}

/// The code shown by the Mac. Its secret encrypts and authenticates both
/// messages and is never sent.
class Invitation {
  Invitation._(this.addresses, this.port, this.secret);

  /// Null for any other code.
  static Invitation? parse(String text) {
    final parts = text.split(' ');
    if (text.length > 400 || parts.length < 4 || parts.length > 7 || parts[0] != 'FLEETBAR1') return null;
    final port = int.tryParse(parts[1]);
    final addresses = parts.sublist(3);
    if (port == null || port < 1 || port > 65535 || addresses.any((a) => InternetAddress.tryParse(a) == null)) {
      return null;
    }
    try {
      final secret = base64Url.decode(base64Url.normalize(parts[2]));
      return secret.length == 32 ? Invitation._(addresses, port, secret) : null;
    } on FormatException {
      return null;
    }
  }

  final List<String> addresses;
  final int port;
  final Uint8List secret;
}

enum PairingSender { phone, mac }

const _nonce = 12, _tag = 16;

GCMBlockCipher _cipher(bool encrypting, Uint8List key, Uint8List nonce, PairingSender sender) =>
    GCMBlockCipher(AESEngine())..init(
      encrypting,
      AEADParameters(KeyParameter(key), _tag * 8, nonce, utf8.encode('FleetBar pairing 1 ${sender.name}')),
    );

Uint8List sealPairing(List<int> message, PairingSender sender, Uint8List key) {
  final random = Random.secure();
  final nonce = Uint8List.fromList([for (var i = 0; i < _nonce; i++) random.nextInt(256)]);
  return Uint8List.fromList([...nonce, ..._cipher(true, key, nonce, sender).process(Uint8List.fromList(message))]);
}

Uint8List openPairing(Uint8List data, PairingSender sender, Uint8List key) {
  if (data.length < _nonce + _tag) throw PairingError.invalid;
  try {
    return _cipher(false, key, data.sublist(0, _nonce), sender).process(data.sublist(_nonce));
  } on InvalidCipherTextException {
    throw PairingError.invalid;
  }
}

/// A host that the Mac has already authorized, with the identities it verified.
class PairedHost {
  PairedHost(this.host, this.fingerprints);

  factory PairedHost.fromJson(Json json) {
    final address = json['address'] as String;
    final user = json['user'] as String;
    final port = json['port'] as int;
    final name = (json['name'] as String).replaceAll(RegExp(r'[\p{C}\u2028\u2029]', unicode: true), ' ').trim();
    final fingerprints = (json['fingerprints'] as List).cast<String>();
    final valid = RegExp(r'^SHA256:[A-Za-z0-9+/]{43}$');
    if (!Host.validAddress(address) ||
        !Host.validUser(user) ||
        port < 1 ||
        port > 65535 ||
        fingerprints.isEmpty ||
        !fingerprints.every(valid.hasMatch)) {
      throw const FormatException();
    }
    return PairedHost(
      Host(
        name: name.isEmpty ? address : String.fromCharCodes(name.runes.take(64)),
        address: address,
        port: port,
        user: user,
      ),
      fingerprints,
    );
  }

  final Host host;
  final List<String> fingerprints;

  /// Prefers the identity that the host presents now. An unexpected one is left
  /// for the person to review, as with any other host.
  Future<Host> verified(Future<String> Function(Host) read) async {
    try {
      final found = await read(host);
      return fingerprints.contains(found) ? host.trusting(found) : host;
    } catch (_) {
      // Not reachable right now. It is checked again on every connection.
      return host.trusting(fingerprints.first);
    }
  }
}

typedef PairingResult = ({List<PairedHost> hosts, List<String> failed});

/// One attempt with one code.
class Pairing {
  Pairing(this.invitation);

  static const _limit = 64 * 1024;
  final Invitation invitation;
  Socket? _socket;
  bool _closed = false;

  /// Sends the name and public key, then waits for the person to decide on the Mac.
  Future<PairingResult> run({
    required String name,
    required String publicKey,
    void Function()? onWaiting,
    Duration patience = const Duration(seconds: 150),
  }) async {
    final socket = _socket = await _connect();
    try {
      final body = sealPairing(
        utf8.encode(jsonEncode({'name': name, 'key': publicKey})),
        PairingSender.phone,
        invitation.secret,
      );
      socket.add((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List());
      socket.add(body);
      onWaiting?.call();
      final reply = openPairing(await _frame(socket).timeout(patience), PairingSender.mac, invitation.secret);
      final json = jsonDecode(utf8.decode(reply)) as Json;
      if (json['denied'] == true) throw PairingError.denied;
      return (
        hosts: [for (final host in json['hosts'] as List) PairedHost.fromJson(host as Json)],
        failed: (json['failed'] as List).cast<String>(),
      );
    } on PairingError {
      rethrow;
    } on SocketException {
      throw PairingError.closed;
    } on TimeoutException {
      throw PairingError.closed;
    } catch (_) {
      throw PairingError.invalid;
    } finally {
      socket.destroy();
    }
  }

  Future<Socket> _connect() async {
    for (final address in invitation.addresses) {
      try {
        final socket = await Socket.connect(address, invitation.port, timeout: const Duration(seconds: 4));
        if (!_closed) return socket;
        socket.destroy();
      } on SocketException {
        // Try the next one.
      }
      if (_closed) throw PairingError.closed;
    }
    throw PairingError.unreachable;
  }

  static Future<Uint8List> _frame(Socket socket) async {
    final buffer = BytesBuilder(copy: false);
    int? length;
    await for (final chunk in socket) {
      buffer.add(chunk);
      if (length == null && buffer.length >= 4) {
        length = ByteData.sublistView(buffer.toBytes()).getUint32(0);
        if (length > _limit) throw PairingError.invalid;
      }
      if (length != null && buffer.length >= 4 + length) return buffer.toBytes().sublist(4, 4 + length);
    }
    throw PairingError.closed;
  }

  void close() {
    _closed = true;
    _socket?.destroy();
  }
}
