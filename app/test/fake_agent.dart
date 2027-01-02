import 'dart:async';
import 'dart:convert';

import 'package:fleetbar/core/readings.dart';
import 'package:fleetbar/core/session.dart';

/// Records the requests and lets a test decide every byte that comes back.
class FakeAgent implements AgentChannel {
  FakeAgent({this.respond});

  /// Answers automatically when it returns a result for the operation.
  final Json? Function(String operation)? respond;
  final requests = <Json>[];
  final _output = StreamController<List<int>>();
  final _exitCode = Completer<int?>();
  bool closed = false;
  bool broken = false;

  void sendBytes(List<int> bytes) => closed ? null : _output.add(bytes);
  void send(String text) => sendBytes(utf8.encode(text));
  void reply(int id, Json result) => send('${jsonEncode({'v': 1, 'id': id, 'result': result})}\n');
  Future<void> exit(int status) {
    _exitCode.complete(status);
    return _output.close();
  }

  @override
  Stream<List<int>> get output => _output.stream;

  @override
  Future<int?> get exitCode => _exitCode.future;

  @override
  void write(List<int> data) {
    if (broken || closed) throw StateError('closed');
    final request = jsonDecode(utf8.decode(data)) as Json;
    requests.add(request);
    final result = respond?.call(request['op'] as String);
    if (result != null) reply(request['id'] as int, result);
  }

  @override
  void close() {
    closed = true;
    if (!_exitCode.isCompleted) _exitCode.complete(null);
    unawaited(_output.close());
  }
}

Json sampleJson({double cpu = 54, double ram = 67, double free = 184, String os = 'linux'}) => {
  'os': os,
  'cpu': {
    'cores': 16,
    'usedPercent': cpu,
    'load1m': 7.24,
    'temperatureC': 61,
    'logicalPercent': [98, 72, 11, 86, 54, 80, 14, 35, 91, 23, 71, 4, 88, 85, 10, 34],
  },
  'memory': {'totalGiB': 32, 'availableGiB': 10.6, 'usedPercent': ram},
  'disk': {'availableGiB': free, 'totalGiB': 512, 'reservedGiB': 0},
  'network': {
    'rxBytesPerSecond': 12300000,
    'txBytesPerSecond': 845000,
    'latencyMs': 9,
    'packetLossPercent': 0,
    'speedTestSupported': false,
  },
  'processesSupported': true,
  'disksSupported': true,
};

const _gib = 1 << 30;

Json disksJson() => {
  'volumes': [
    {
      'id': '8:1', 'disk': 'sda', 'name': '/', 'primary': true, //
      'totalBytes': 512 * _gib, 'availableBytes': 184 * _gib, 'reservedBytes': 0,
    },
    {
      'id': '259:1', 'disk': 'nvme0n1', 'name': '/srv/media', 'primary': false, //
      'totalBytes': 2000 * _gib, 'availableBytes': 90 * _gib, 'reservedBytes': 0,
    },
  ],
  'unmounted': [
    {'disk': 'sdb', 'totalBytes': 1000 * _gib},
  ],
  'partial': false,
};

Json processesJson({String? asked}) {
  const names = ['postgres', 'node', 'dockerd', 'ffmpeg', 'nginx'];
  final rows = [
    for (final (index, name) in names.indexed)
      {
        'pid': 900 + index, 'name': name, 'cpuPercent': 92.4 / (index + 1), 'rssBytes': (index + 1) * 300 << 20, //
        if (name != 'dockerd') 'token': 'token-$index',
        if (name == asked) 'endRequested': true,
      },
  ];
  return {'byCpu': rows, 'byMemory': rows.reversed.toList()};
}

Json? demo(String operation) => switch (operation) {
  'sample' => sampleJson(),
  'disks' => disksJson(),
  'processes' => processesJson(),
  'endProcess' => {'sent': true},
  _ => null,
};
