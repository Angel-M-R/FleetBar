import 'dart:math';

/// Parsers for protocol 1 of fleetbar-agent. See service/README.md.
/// A malformed required field throws, a malformed optional one reads as null.
typedef Json = Map<String, dynamic>;

double? _number(Object? value, {double min = 0, double max = double.maxFinite}) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number >= min && number <= max ? number : null;
}

class Cpu {
  Cpu._(this.cores, this.used, this.load, this.temperature, this.logical);

  factory Cpu.fromJson(Json json) {
    final cores = json['cores'] as int;
    final values = json['logicalPercent'];
    // Never shift indices or discard the host for a malformed optional sample.
    final valid = cores >= 1 && cores <= 1024 && values is List && values.length == cores;
    final temperature = _number(json['temperatureC'], max: 130);
    return Cpu._(
      cores,
      _number(json['usedPercent'], max: 100),
      _number(json['load1m']),
      temperature == 0 ? null : temperature,
      valid ? [for (final value in values) _number(value, max: 100)] : null,
    );
  }

  final int cores;
  final double? used;
  final double? load;
  final double? temperature;
  final List<double?>? logical;
}

class Memory {
  Memory._(this.totalGiB, this.availableGiB, this.used);

  static Memory? tryParse(Object? json) {
    if (json is! Json) return null;
    final total = _number(json['totalGiB']);
    final available = total == null ? null : _number(json['availableGiB'], max: total);
    return available == null ? null : Memory._(total!, available, _number(json['usedPercent'], max: 100));
  }

  final double totalGiB;
  final double availableGiB;
  final double? used;
}

class DiskUsage {
  DiskUsage._(this.usedGiB, this.totalGiB, this.reservedGiB);

  static DiskUsage? of({required double free, required double total, double reserved = 0}) {
    if (!total.isFinite || total <= 0 || reserved < 0 || reserved >= total) return null;
    // Readings are rounded to 0.1 GiB. Never invent a percentage beyond that.
    if (free < 0 || free > total - reserved + 0.05) return null;
    return DiskUsage._(max(0, total - reserved - free), total, reserved);
  }

  final double usedGiB;
  final double totalGiB;
  final double reservedGiB;
  double get percent => usedGiB / totalGiB * 100;
}

class Network {
  Network.fromJson(Json json)
    : download = _number(json['rxBytesPerSecond']),
      upload = _number(json['txBytesPerSecond']),
      latencyMs = _number(json['latencyMs']),
      lossPercent = _number(json['packetLossPercent'], max: 100);

  final double? download;
  final double? upload;
  final double? latencyMs;
  final double? lossPercent;
}

/// One answer to the `sample` operation, stamped with the phone's clock.
class Sample {
  Sample._({
    required this.time,
    required this.os,
    this.cpu,
    this.memory,
    this.freeGiB,
    this.disk,
    this.network,
    required this.hasProcesses,
    required this.hasDisks,
  });

  factory Sample.fromJson(Json json, DateTime time) {
    final cpu = json['cpu'];
    final disk = switch (json['disk']) {
      final Json disk => disk,
      _ => null,
    };
    final network = json['network'];
    final free = _number(disk?['availableGiB']);
    final total = _number(disk?['totalGiB']);
    return Sample._(
      time: time,
      os: json['os'] as String,
      cpu: cpu is Json ? Cpu.fromJson(cpu) : null,
      memory: Memory.tryParse(json['memory']),
      freeGiB: free,
      disk: free == null || total == null
          ? null
          : DiskUsage.of(free: free, total: total, reserved: _number(disk?['reservedGiB']) ?? 0),
      network: network is Json ? Network.fromJson(network) : null,
      hasProcesses: json['processesSupported'] == true,
      hasDisks: json['disksSupported'] == true,
    );
  }

  final DateTime time;
  final String os;
  final Cpu? cpu;
  final Memory? memory;
  final double? freeGiB;
  final DiskUsage? disk;
  final Network? network;
  final bool hasProcesses;
  final bool hasDisks;

  String get system => switch (os) {
    'darwin' => 'macOS',
    'linux' => 'Linux',
    _ => os,
  };
}

/// The last five minutes of actual samples.
class History {
  static const period = Duration(minutes: 5);
  final List<Sample> _samples = [];

  List<Sample> get samples => _samples;

  void add(Sample sample) {
    _samples.removeWhere((old) => sample.time.difference(old.time) > period);
    if (_samples.isEmpty || sample.time.isAfter(_samples.last.time)) _samples.add(sample);
    if (_samples.length > 61) _samples.removeRange(0, _samples.length - 61);
  }
}

final _control = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');
final _deviceId = RegExp(r'^[A-Za-z0-9+\-.:_]{1,64}$');

class ProcessReading {
  ProcessReading._(this.pid, this.name, this.cpu, this.bytes, this.token, this.endRequested);

  factory ProcessReading.fromJson(Json json) {
    final pid = json['pid'] as int;
    final raw = json['name'] as String;
    final cpu = _number(json['cpuPercent']);
    final bytes = json['rssBytes'] as int;
    if (pid < 1 || pid > 0x7fffffff || raw.runes.length > 256 || cpu == null || bytes < 0) {
      throw const FormatException('Invalid process');
    }
    final name = raw.replaceAll(_control, ' ').trim();
    final token = json['token'];
    return ProcessReading._(
      pid,
      name.isEmpty ? 'Proceso $pid' : name,
      cpu,
      bytes,
      token is String && token.isNotEmpty && token.length <= 128 ? token : null,
      json['endRequested'] == true,
    );
  }

  final int pid;
  final String name;

  /// Seals the PID with its start time. Null for processes the agent cannot end.
  final String? token;

  /// Already asked to quit, so the next step is to force it.
  final bool endRequested;
  final double cpu;
  final int bytes;
}

class ProcessLists {
  ProcessLists.fromJson(Json json, this.time) : byCpu = _rows(json['byCpu']), byMemory = _rows(json['byMemory']);

  static List<ProcessReading> _rows(Object? value) {
    final rows = [for (final row in value as List) ProcessReading.fromJson(row as Json)];
    if (rows.length > 10 || {for (final row in rows) row.pid}.length != rows.length) {
      throw const FormatException('Invalid process list');
    }
    return rows;
  }

  final DateTime time;
  final List<ProcessReading> byCpu;
  final List<ProcessReading> byMemory;
}

const _maxBytes = (1 << 53) - 1;
double _gib(int bytes) => bytes / (1 << 30);

class Volume {
  Volume._(this.id, this.disk, this.name, this.primary, this.freeGiB, this.usage);

  factory Volume.fromJson(Json json) {
    final id = json['id'] as String;
    final disk = json['disk'] as String?;
    final name = json['name'] as String;
    final total = json['totalBytes'] as int;
    final free = json['availableBytes'] as int;
    final reserved = json['reservedBytes'] as int;
    final usage = DiskUsage.of(free: _gib(free), total: _gib(total), reserved: _gib(reserved));
    if (!_deviceId.hasMatch(id) ||
        (disk != null && !_deviceId.hasMatch(disk)) ||
        name.trim().isEmpty ||
        name.length > 128 ||
        name.contains(_control) ||
        total > _maxBytes ||
        free > total - reserved ||
        usage == null) {
      throw const FormatException('Invalid volume');
    }
    return Volume._(id, disk, name, json['primary'] as bool, _gib(free), usage);
  }

  final String id;
  final String? disk;
  final String name;
  final bool primary;
  final double freeGiB;
  final DiskUsage usage;
}

class DiskInventory {
  DiskInventory._(this.volumes, this.unmounted, this.partial);

  factory DiskInventory.fromJson(Json json) {
    final volumes = [for (final v in json['volumes'] as List) Volume.fromJson(v as Json)];
    final unmounted = [
      for (final unit in json['unmounted'] as List)
        (disk: (unit as Json)['disk'] as String, bytes: unit['totalBytes'] as int),
    ];
    final mounted = {for (final volume in volumes) ?volume.disk};
    final loose = {for (final unit in unmounted) unit.disk};
    if (volumes.length > 32 ||
        unmounted.length > 32 ||
        {for (final volume in volumes) volume.id}.length != volumes.length ||
        volumes.where((volume) => volume.primary).length > 1 ||
        loose.length != unmounted.length ||
        loose.any(mounted.contains) ||
        unmounted.any((u) => !_deviceId.hasMatch(u.disk) || u.bytes < 1 || u.bytes > _maxBytes)) {
      throw const FormatException('Invalid disk inventory');
    }
    return DiskInventory._(volumes, [
      for (final unit in unmounted) (disk: unit.disk, totalGiB: _gib(unit.bytes)),
    ], json['partial'] as bool);
  }

  final List<Volume> volumes;
  final List<({String disk, double totalGiB})> unmounted;
  final bool partial;

  /// A logical volume can span physical drives. Avoid guessing the count.
  int? get diskCount {
    if (partial || volumes.any((volume) => volume.disk == null)) return null;
    return {for (final volume in volumes) volume.disk}.length + unmounted.length;
  }
}
