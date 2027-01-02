import 'dart:io';
import 'dart:math';

import 'package:fleetbar/core/fleet.dart';
import 'package:fleetbar/core/host.dart';
import 'package:fleetbar/core/readings.dart';
import 'package:fleetbar/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/fake_agent.dart';

/// Run through tool/e2e.sh, which authorizes the key that the app generates.
const _fixture = String.fromEnvironment('FIXTURE_HOST');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> capture(WidgetTester tester, String name) async {
    FocusManager.instance.primaryFocus?.unfocus();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await binding.takeScreenshot(name);
  }

  Future<void> waitFor(WidgetTester tester, Finder finder, {int seconds = 30}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(end)) fail('Never appeared: $finder');
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  setUpAll(() async {
    await (await SharedPreferences.getInstance()).clear();
    // The iOS keychain survives a reinstall, with a key that is already authorized.
    await const FlutterSecureStorage().deleteAll();
    if (Platform.isAndroid) await binding.convertFlutterSurfaceToImage();
  });

  testWidgets('sets up a host over SSH', skip: _fixture.isEmpty, (tester) async {
    final fleet = await Fleet.load();
    expect((await Fleet.load()).key.publicKey, fleet.key.publicKey, reason: 'the key is stored securely');
    await tester.pumpWidget(FleetBarApp(fleet: fleet));
    await capture(tester, '1-welcome');
    await tester.tap(find.widgetWithText(FilledButton, 'Añadir equipo'));
    await waitFor(tester, find.text('Continuar'));
    final fields = find.byType(TextFormField);
    for (final (index, text) in [_fixture, 'monitor', '2222', 'Fixture'].indexed) {
      await tester.enterText(fields.at(index), text);
    }
    await capture(tester, '2-add');
    await tester.tap(find.text('Continuar'));
    await waitFor(tester, find.text('Coincide'));
    await capture(tester, '3-identity');
    await tester.tap(find.text('Coincide'));
    await waitFor(tester, find.text('Autorizar este móvil'));
    await capture(tester, '4-unauthorized');
    await tester.tap(find.text('Autorizar este móvil'));
    await waitFor(tester, find.text('Copiar'));
    await capture(tester, '5-key');
    debugPrint('FLEETBAR_INSTALL:${fleet.key.installCommand}', wrapWidth: null);
    await tester.pageBack();
    await waitFor(tester, find.text('Reintentar'));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('Reintentar'));
    await waitFor(tester, find.text('Memoria'));
    await tester.tap(find.text('Procesos'));
    await waitFor(tester, find.text('sshd'), seconds: 15);
    expect(fleet.online, 1);
    await fleet.remove(fleet.machines.single);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    testWidgets('shows example data in ${brightness.name}', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final fleet = await _example();
      await tester.pumpWidget(FleetBarApp(key: UniqueKey(), fleet: fleet));
      await waitFor(tester, find.textContaining('5 de 5'));
      await capture(tester, 'fleet-${brightness.name}');
      await tester.tap(find.text('Build Server'));
      await waitFor(tester, find.text('Memoria'));
      await tester.tap(find.text('CPU'));
      await capture(tester, 'machine-${brightness.name}');
      await tester.drag(find.text('Memoria'), const Offset(0, -400));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Disco'));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.text('Disco'), const Offset(0, -300));
      await capture(tester, 'disks-${brightness.name}');
      await tester.tap(find.text('Procesos'));
      await waitFor(tester, find.text('postgres'));
      await capture(tester, 'processes-${brightness.name}');
      await tester.pumpWidget(const SizedBox());
      for (final machine in [...fleet.machines]) {
        await fleet.remove(machine);
      }
    });
  }
}

/// Made-up machines with four minutes of history.
Future<Fleet> _example() async {
  await (await SharedPreferences.getInstance()).clear();
  const machines = {
    'Build Server': (54.0, 67.0, 184.0, 'linux'),
    'Este portátil': (31.0, 46.0, 276.0, 'darwin'),
    'Media Server': (40.0, 79.0, 133.0, 'linux'),
    'NAS': (15.0, 24.0, 200.0, 'linux'),
    'Studio': (92.0, 54.0, 17.0, 'darwin'),
  };
  Json sample(String name, int step) {
    final (cpu, ram, free, os) = machines[name]!;
    final wave = sin(step / 3 + name.length) * 9 + sin(step / 1.7) * 5;
    final json = sampleJson(cpu: step == 0 ? cpu : (cpu + wave).clamp(2, 99), ram: ram, free: free, os: os);
    final logical = (json['cpu'] as Json)['logicalPercent'] as List;
    (json['cpu'] as Json)
      ..['temperatureC'] = 38 + cpu / 2 + wave / 4
      ..['logicalPercent'] = [
        for (final (index, value) in logical.indexed)
          ((value as num) + (step == 0 ? 0 : sin(step * (index + 2) / 5) * 25)).clamp(0, 100),
      ];
    (json['network'] as Json)
      ..['rxBytesPerSecond'] = (cpu * 2.2e5) * (1 + sin(step / 2) * 0.7)
      ..['txBytesPerSecond'] = (ram * 1.3e4) * (1 + sin(step / 4) * 0.4);
    return json;
  }

  final fleet = await Fleet.load(
    open: (host, _) async => FakeAgent(respond: (op) => op == 'sample' ? sample(host.name, 0) : demo(op)),
  );
  final now = DateTime.now();
  for (final name in machines.keys) {
    final address = '${name.split(' ').first.toLowerCase()}.local';
    final machine = await fleet.save(Host(name: name, address: address, user: 'monitor', fingerprint: 'SHA256:x'));
    for (var step = 48; step > 0; step--) {
      machine.history.add(Sample.fromJson(sample(name, step), now.subtract(Duration(seconds: 5 * step))));
    }
  }
  return fleet;
}
