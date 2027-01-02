import 'package:fleetbar/core/format.dart';
import 'package:fleetbar/core/host.dart';
import 'package:fleetbar/core/levels.dart';
import 'package:fleetbar/core/readings.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_agent.dart';

void main() {
  final now = DateTime(2027, 1, 2, 10);

  test('reads a complete sample', () {
    final sample = Sample.fromJson(sampleJson(), now);
    expect(sample.system, 'Linux');
    expect(sample.cpu!.logical, hasLength(16));
    expect(diskPercent(sample.disk!), '64%');
    expect(usedSpace(sample.disk!), '328 de 512 GiB usados');
    expect(rate(sample.network!.download), '12,3 MB/s');
    expect(rate(sample.network!.upload), '845 kB/s');
  });

  test('a bad optional reading does not hide the others', () {
    final json = sampleJson();
    (json['cpu'] as Json)
      ..['logicalPercent'] = [1, 2]
      ..['usedPercent'] = 130
      ..['temperatureC'] = 0;
    json['network'] = {'rxBytesPerSecond': 'no', 'packetLossPercent': 101, 'latencyMs': 3};
    json['memory'] = null;
    final sample = Sample.fromJson(json, now);
    expect(sample.cpu!.logical, isNull);
    expect(sample.cpu!.used, isNull);
    expect(sample.cpu!.temperature, isNull);
    expect(sample.memory, isNull);
    expect(sample.network!.download, isNull);
    expect(sample.network!.lossPercent, isNull);
    expect(sample.network!.latencyMs, 3);

    for (final bad in ['text', 3, []]) {
      final sample = Sample.fromJson({...sampleJson(), 'cpu': bad, 'memory': bad, 'disk': bad}, now);
      expect((sample.cpu, sample.memory, sample.freeGiB, sample.disk), (null, null, null, null));
    }
    for (final bad in [(-1, 0), (32, 33), (double.nan, 1), (32, null)]) {
      expect(Memory.tryParse({'totalGiB': bad.$1, 'availableGiB': bad.$2}), isNull, reason: '$bad');
    }
  });

  test('disk usage counts reserved blocks apart and rejects impossible sizes', () {
    final usage = DiskUsage.of(free: 112.1, total: 225.2, reserved: 2.3)!;
    expect(percent(usage.percent), '49%');
    expect(usedSpace(usage), '110,8 de 225,2 GiB usados');
    expect(DiskUsage.of(free: 300, total: 225.2), isNull);
    expect(DiskUsage.of(free: 1, total: 0), isNull);
    expect(DiskUsage.of(free: 0, total: 10)!.percent, 100);
  });

  test('levels follow the displayed precision', () {
    expect(ReadingLevel.utilization(69.4), ReadingLevel.normal);
    expect(ReadingLevel.utilization(69.5), ReadingLevel.elevated);
    expect(ReadingLevel.utilization(80), ReadingLevel.high);
    expect(ReadingLevel.utilization(89.7), ReadingLevel.critical);
    expect(ReadingLevel.temperature(75), ReadingLevel.elevated);
    expect(ReadingLevel.temperature(95), ReadingLevel.critical);
    expect(ReadingLevel.freeSpace(20.04), ReadingLevel.critical);
    expect(ReadingLevel.freeSpace(20.1), ReadingLevel.high);
    expect(ReadingLevel.freeSpace(50), ReadingLevel.elevated);
    expect(ReadingLevel.freeSpace(50.1), ReadingLevel.normal);
    expect(ReadingLevel.freeSpace(null), ReadingLevel.missing);
  });

  test('formats numbers in Spanish', () {
    expect(number(10), '10');
    expect(number(100, digits: 0), '100');
    expect(number(7.24, digits: 2), '7,24');
    expect(percent(0.4), '<1%');
    expect(percent(null), '—');
    expect(space(3174.4), '3,1 TiB');
    expect(freeSpace(1), '1 GiB libre');
    expect(rate(999.6), '1 kB/s');
    expect(latency(123.4), '123 ms');
    expect(processMemory(0), '0 B');
    expect(processMemory(3 << 29), '1,5 GiB');
    expect(processCpu(0.04), '<0,1%');
  });

  test('disk inventory validates identity and sizes', () {
    final inventory = DiskInventory.fromJson(disksJson());
    expect(inventory.diskCount, 3);
    expect(inventory.unmounted.single.totalGiB, 1000);
    Json broken(void Function(Json) change) {
      final json = disksJson();
      change(json);
      return json;
    }

    for (final json in [
      broken((j) => (j['volumes'] as List)[1]['id'] = '8:1'),
      broken((j) => (j['volumes'] as List)[1]['primary'] = true),
      broken((j) => (j['volumes'] as List)[0]['availableBytes'] = 1 << 50),
      broken((j) => (j['volumes'] as List)[0]['name'] = 'a\nb'),
      broken((j) => (j['unmounted'] as List)[0]['disk'] = 'sda'),
    ]) {
      expect(() => DiskInventory.fromJson(json), throwsFormatException);
    }
  });

  test('process names cannot inject control characters', () {
    final json = processesJson();
    (json['byCpu'] as List)[0]['name'] = ' a\u0000b\n';
    expect(ProcessLists.fromJson(json, now).byCpu.first.name, 'a b');
    (json['byCpu'] as List)[1]['pid'] = 900;
    expect(() => ProcessLists.fromJson(json, now), throwsFormatException);
  });

  test('elapsed time uses the largest unit', () {
    for (final (seconds, text) in [
      (-1, 'hace 0 s'),
      (59, 'hace 59 s'),
      (60, 'hace 1 min'),
      (3600, 'hace 1 h'),
      (172800, 'hace 2 d'),
    ]) {
      expect(elapsed(now, now.add(Duration(seconds: seconds))), text);
    }
  });

  test('history keeps five minutes of distinct samples', () {
    final history = History();
    for (var second = 0; second <= 400; second += 5) {
      history.add(Sample.fromJson(sampleJson(), now.add(Duration(seconds: second))));
    }
    history.add(history.samples.last);
    expect(history.samples, hasLength(61));
    expect(history.samples.first.time, now.add(const Duration(seconds: 100)));
  });

  test('hosts survive storage and validate what reaches SSH', () {
    final host = Host(name: 'NAS', address: 'nas.local', user: 'monitor', fingerprint: 'SHA256:x');
    final copy = Host.fromJson(host.toJson());
    expect(copy.toJson(), host.toJson());
    expect(host.id, hasLength(32));
    for (final ok in [
      'nas',
      '192.168.1.2',
      'fd7a::1',
      '::1',
      '::2',
      '::ffff:192.0.2.1',
      'fe80::1%en0',
      'a_b.example.com',
    ]) {
      expect(Host.validAddress(ok), isTrue, reason: ok);
    }
    for (final bad in ['', '::', '::-x', '-oProxy', 'a b', 'user@host', 'http://x', 'a\nb']) {
      expect(Host.validAddress(bad), isFalse, reason: bad);
    }
    expect(Host.validUser('deploy'), isTrue);
    expect(Host.validUser('a b'), isFalse);
  });
}
