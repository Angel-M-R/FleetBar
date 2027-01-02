@Tags(['ssh'])
library;

import 'dart:io';

import 'package:fleetbar/core/host.dart';
import 'package:fleetbar/core/readings.dart';
import 'package:fleetbar/core/session.dart';
import 'package:fleetbar/core/ssh.dart';
import 'package:flutter_test/flutter_test.dart';

/// Needs tool/fixture.sh. Run with: flutter test --run-skipped --tags ssh
void main() {
  Future<String> docker(List<String> arguments) async {
    final result = await Process.run('docker', ['exec', ...arguments]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return result.stdout as String;
  }

  Future<void> authorize(PhoneKey key, String user) => docker([
    '-u', user, '-e', 'HOME=/home/$user', 'fleetbar-fixture', 'sh', '-c', key.installCommand, //
  ]);

  Host host(String user, [String? fingerprint, int port = 2222]) =>
      Host(name: user, address: '127.0.0.1', port: port, user: user, fingerprint: fingerprint);

  Future<Json> sample(Host host, PhoneKey key) async {
    final session = AgentSession(() => openAgent(host, key));
    try {
      return await session.request(Operation.sample);
    } finally {
      session.close();
    }
  }

  late String fingerprint;
  setUpAll(() async => fingerprint = await readFingerprint(host('monitor')));

  test('shows the same fingerprint as OpenSSH', () async {
    final line = await docker(['fleetbar-fixture', 'ssh-keygen', '-lf', '/etc/ssh/ssh_host_ed25519_key.pub']);
    expect(line.split(' ')[1], fingerprint);
  });

  test('reads every operation with a stored key once it is authorized', () async {
    final key = PhoneKey.fromPem(PhoneKey.generate().toPem());
    final target = host('monitor', fingerprint);
    await expectLater(sample(target, key), throwsA(AgentError.unauthorized));
    await authorize(key, 'monitor');
    final session = AgentSession(() => openAgent(target, key));
    addTearDown(session.close);
    final results = await Future.wait(Operation.values.map(session.request));
    expect(Sample.fromJson(results[0], DateTime.now()).cpu!.cores, greaterThan(0));
    expect(ProcessLists.fromJson(results[1], DateTime.now()).byCpu, isNotEmpty);
    DiskInventory.fromJson(results[2]);
  });

  test('the authorized key cannot run anything but the agent', () async {
    final key = PhoneKey.generate();
    await authorize(key, 'monitor');
    final folder = await Directory.systemTemp.createTemp('fleetbar-key');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/key');
    await file.writeAsString(key.toPem());
    await Process.run('chmod', ['600', file.path]);
    final result = await Process.run('sh', [
      '-c',
      'echo \'{"v":1,"id":7,"op":"none"}\' | ssh -F /dev/null -i "\$0" -p 2222 -o BatchMode=yes -o IdentitiesOnly=yes '
          '-o IdentityAgent=none -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null monitor@127.0.0.1 id',
      file.path,
    ]);
    expect('${result.stdout}'.trim(), '{"v":1,"id":7,"error":"unsupported"}');
  });

  test('stops before authenticating when the identity is new or different', () async {
    final key = PhoneKey.generate();
    await expectLater(sample(host('monitor'), key), throwsA(AgentError.unverified));
    await expectLater(sample(host('monitor', 'SHA256:other'), key), throwsA(AgentError.identityChanged));
  });

  test('reports a missing agent and an unreachable host', () async {
    final key = PhoneKey.generate();
    await authorize(key, 'empty');
    await expectLater(sample(host('empty', fingerprint), key), throwsA(AgentError.setup));
    await expectLater(readFingerprint(host('monitor', null, 1)), throwsA(AgentError.unreachable));
  });
}
