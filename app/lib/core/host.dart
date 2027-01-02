import 'dart:math';

import 'readings.dart';

/// Where to connect and which SSH identity the user confirmed for it.
class Host {
  Host({String? id, required this.name, required this.address, this.port = 22, required this.user, this.fingerprint})
    : id = id ?? _newId();

  factory Host.fromJson(Json json) => Host(
    id: json['id'] as String,
    name: json['name'] as String,
    address: json['address'] as String,
    port: json['port'] as int,
    user: json['user'] as String,
    fingerprint: json['fingerprint'] as String?,
  );

  final String id;
  final String name;
  final String address;
  final int port;
  final String user;

  /// `SHA256:…` as printed by OpenSSH. Null until the user confirms it.
  final String? fingerprint;

  Json toJson() => {'id': id, 'name': name, 'address': address, 'port': port, 'user': user, 'fingerprint': fingerprint};

  Host trusting(String fingerprint) =>
      Host(id: id, name: name, address: address, port: port, user: user, fingerprint: fingerprint);

  /// False when earlier readings could come from another host.
  bool sameMachine(Host other) =>
      sameDestination(other) &&
      user == other.user &&
      (fingerprint == null || other.fingerprint == null || fingerprint == other.fingerprint);

  bool sameDestination(Host other) => address == other.address && port == other.port;

  static String _newId() {
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  static bool validAddress(String value) =>
      RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._:%-]{0,252}$|^::[A-Fa-f0-9][A-Fa-f0-9:.]{0,44}$').hasMatch(value);
  static bool validUser(String value) => RegExp(r'^[^\s:@\x00-\x1f]{1,64}$').hasMatch(value);
}
