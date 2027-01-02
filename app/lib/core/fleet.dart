import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host.dart';
import 'pairing.dart';
import 'readings.dart';
import 'session.dart';
import 'ssh.dart';

/// Replaced in tests, where readings have to age.
DateTime Function() readClock = DateTime.now;

enum Condition {
  live('En línea'),
  connecting('Conectando…'),
  stale('Sin datos recientes'),
  offline('Desconectado');

  const Condition(this.label);
  final String label;
}

/// A host with its connection and recent readings.
class Machine {
  Machine(this.host, this._session);

  Host host;
  final AgentSession _session;
  History history = History();
  Sample? _last;
  AgentError? error;
  bool _polling = false;
  DateTime _next = DateTime.fromMillisecondsSinceEpoch(0);

  /// Waiting for an answer, with nothing recent to show.
  bool get loading => _polling && (condition == Condition.stale || condition == Condition.connecting);

  DateTime? get lastSeen => _last?.time;

  Condition get condition {
    if (error != null) return Condition.offline;
    final seen = lastSeen;
    if (seen == null) return Condition.connecting;
    return readClock().difference(seen) > const Duration(seconds: 15) ? Condition.stale : Condition.live;
  }

  /// The last known readings, whatever their age. Show them next to the condition.
  Sample? get lastSample => _last;
}

typedef AgentOpener = Future<AgentChannel> Function(Host host, PhoneKey key);

/// Connects to every host while the app is on screen, and to none otherwise.
class Fleet extends ChangeNotifier {
  Fleet._(this._preferences, this.key, this._open, List<Host> hosts) {
    machines = [for (final host in hosts) _machine(host)];
  }

  static const _hostsKey = 'hosts';
  static const _keyName = 'ssh-key';
  static const _interval = Duration(seconds: 5);

  static Future<Fleet> load({AgentOpener open = openAgent, PhoneKey? key}) async {
    final preferences = await SharedPreferences.getInstance();
    final saved = jsonDecode(preferences.getString(_hostsKey) ?? '[]') as List;
    return Fleet._(preferences, key ?? await _loadKey(), open, [for (final host in saved) Host.fromJson(host as Json)]);
  }

  static Future<PhoneKey> _loadKey() async {
    // Tied to this device: the key is not part of backups or migrations.
    const storage = FlutterSecureStorage(
      iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
    );
    final saved = await storage.read(key: _keyName);
    if (saved != null) return PhoneKey.fromPem(saved);
    final key = PhoneKey.generate();
    await storage.write(key: _keyName, value: key.toPem());
    return key;
  }

  final SharedPreferences _preferences;
  final PhoneKey key;
  final AgentOpener _open;
  late final List<Machine> machines;
  Timer? _timer;

  /// When the most recent reading of any host arrived.
  DateTime? get updatedAt => machines
      .map((machine) => machine.lastSeen)
      .nonNulls
      .fold(null, (latest, seen) => latest == null || seen.isAfter(latest) ? seen : latest);

  int get online => machines.where((machine) => machine.condition == Condition.live).length;

  Machine _machine(Host host) {
    late final Machine machine;
    // Read the host on each attempt, since its identity can be confirmed later.
    machine = Machine(host, AgentSession(() => _open(machine.host, key)));
    return machine;
  }

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _tick();
      // Readings age even when nothing arrives.
      notifyListeners();
    });
    refresh();
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    for (final machine in machines) {
      machine._session.close();
    }
  }

  /// Completes when every host has answered or failed.
  Future<void> refresh() {
    for (final machine in machines) {
      machine._next = DateTime.fromMillisecondsSinceEpoch(0);
    }
    return Future.wait(_tick());
  }

  List<Future<void>> _tick() {
    final now = readClock();
    return [
      for (final machine in machines)
        if (!machine._polling && !machine._next.isAfter(now)) _poll(machine),
    ];
  }

  // Hosts are independent, so a slow one never delays the others.
  Future<void> _poll(Machine machine) async {
    machine._polling = true;
    machine._next = readClock().add(_interval);
    final target = machine.host;
    AgentError? failure;
    try {
      final sample = _decode(await machine._session.request(Operation.sample), Sample.fromJson);
      if (target.sameMachine(machine.host)) {
        machine._last = sample;
        machine.history.add(sample);
      }
    } on AgentError catch (error) {
      failure = error;
    }
    machine._polling = false;
    // Going to the background or editing the host closes the connection on purpose.
    if (_timer == null || !machines.contains(machine)) return;
    if (!identical(target, machine.host)) {
      _tick();
      return;
    }
    machine.error = failure;
    if (failure != null) {
      machine._next = readClock().add(Duration(seconds: failure.retrySeconds));
    }
    notifyListeners();
  }

  Future<ProcessLists> processes(Machine machine) async =>
      _decode(await _request(machine, Operation.processes), ProcessLists.fromJson);

  Future<DiskInventory> disks(Machine machine) async =>
      _decode(await _request(machine, Operation.disks), (json, _) => DiskInventory.fromJson(json));

  /// Asks a process to quit, or forces it if it was already asked. Never retried.
  Future<void> endProcess(Machine machine, ProcessReading process) async {
    final reply = await _request(machine, Operation.endProcess, {
      'pid': process.pid,
      'token': process.token,
      if (process.endRequested) 'force': true,
    });
    if (reply['sent'] != true) throw AgentError.invalidResponse;
  }

  // A screen left open must not reconnect while the app is in the background.
  Future<Json> _request(Machine machine, Operation operation, [Json target = const {}]) async =>
      _timer == null ? throw AgentError.network : machine._session.request(operation, target);

  void cancelDisks(Machine machine) => machine._session.cancelDisks();

  static T _decode<T>(Json json, T Function(Json, DateTime) parse) {
    try {
      return parse(json, readClock());
    } on FormatException {
      throw AgentError.invalidResponse;
    } on TypeError {
      throw AgentError.invalidResponse;
    }
  }

  /// Adds a host or replaces the one with the same ID.
  Future<Machine> save(Host host) async {
    var machine = machines.where((machine) => machine.host.id == host.id).firstOrNull;
    if (machine == null) {
      machine = _machine(host);
      machines.add(machine);
    } else {
      if (!machine.host.sameMachine(host)) {
        machine._last = null;
        machine.history = History();
      }
      machine.host = host;
      machine.error = null;
      machine._session.close();
    }
    machine._next = DateTime.fromMillisecondsSinceEpoch(0);
    notifyListeners();
    if (_timer != null) _tick();
    await _persist();
    return machine;
  }

  /// Adds the hosts authorized from the Mac. Pairing again refreshes the same
  /// ones and keeps the names chosen here.
  Future<void> adopt(List<PairedHost> paired, Future<String> Function(Host) readFingerprint) async {
    final hosts = await Future.wait([for (final entry in paired) entry.verified(readFingerprint)]);
    for (final host in hosts) {
      final known = machines
          .map((machine) => machine.host)
          .where((other) => other.sameDestination(host) && other.user == host.user)
          .firstOrNull;
      await save(
        known == null
            ? host
            : Host(
                id: known.id,
                name: known.name,
                address: host.address,
                port: host.port,
                user: host.user,
                fingerprint: host.fingerprint,
              ),
      );
    }
  }

  Future<void> remove(Machine machine) async {
    machines.remove(machine);
    machine._session.close();
    notifyListeners();
    await _persist();
  }

  /// The list keeps the order chosen by the person. New hosts go last.
  Future<void> move(int from, int to) async {
    machines.insert(to, machines.removeAt(from));
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() =>
      _preferences.setString(_hostsKey, jsonEncode([for (final machine in machines) machine.host.toJson()]));

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
