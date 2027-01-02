import 'package:fleetbar/core/fleet.dart';
import 'package:fleetbar/core/host.dart';
import 'package:fleetbar/core/readings.dart';
import 'package:fleetbar/core/session.dart';
import 'package:fleetbar/core/ssh.dart';
import 'package:fleetbar/ui/app.dart';
import 'package:fleetbar/ui/host_screen.dart';
import 'package:fleetbar/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_agent.dart';

void main() {
  final key = PhoneKey.generate();
  final agents = <FakeAgent>[];
  late Fleet fleet;
  // What the next connection finds.
  AgentError? failure;
  var processes = processesJson();
  var silent = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    agents.clear();
    failure = null;
    silent = false;
    processes = processesJson();
    fingerprintReader = (_) async => 'SHA256:abc';
    readClock = DateTime.now;
  });
  tearDownAll(() => fingerprintReader = readFingerprint);

  Future<void> launch(WidgetTester tester, {List<Host> hosts = const [], Size size = const Size(390, 844)}) async {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    fleet = await Fleet.load(
      key: key,
      open: (host, _) async {
        if (failure != null) throw failure!;
        final agent = FakeAgent(respond: (op) => silent ? null : (op == 'processes' ? processes : demo(op)));
        agents.add(agent);
        return agent;
      },
    );
    for (final host in hosts) {
      await fleet.save(host);
    }
    await tester.pumpWidget(FleetBarApp(fleet: fleet));
    await settle(tester);
  }

  Host host(String name) => Host(name: name, address: 'nas.local', user: 'monitor', fingerprint: 'SHA256:abc');

  testWidgets('adds a host only after its identity is confirmed', (tester) async {
    await launch(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Añadir equipo'));
    await settle(tester);
    await tester.tap(find.text('Continuar'));
    await settle(tester);
    expect(find.textContaining('Escribe una dirección IP'), findsOneWidget);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), ' nas.local ');
    await tester.enterText(fields.at(1), 'monitor');
    await tester.tap(find.text('Continuar'));
    await settle(tester);
    expect(find.text('SHA256:abc'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    expect(fleet.machines, isEmpty);
    expect(agents, isEmpty, reason: 'nothing connects before the confirmation');

    await tester.tap(find.text('Continuar'));
    await settle(tester);
    await tester.tap(find.text('Coincide'));
    await settle(tester);
    expect(find.text('Memoria'), findsOneWidget);
    expect(fleet.machines.single.host.fingerprint, 'SHA256:abc');
    final stored = await Fleet.load(key: key);
    expect(stored.machines.single.host.name, 'nas.local');
  });

  testWidgets('a changed identity needs a new confirmation', (tester) async {
    failure = AgentError.identityChanged;
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    fingerprintReader = (_) async => 'SHA256:new';
    await tester.tap(find.text('Revisar identidad'));
    await settle(tester);
    expect(find.text('La identidad ha cambiado'), findsOneWidget);
    failure = null;
    await tester.tap(find.text('Coincide'));
    await settle(tester);
    expect(fleet.machines.single.host.fingerprint, 'SHA256:new');
    expect(find.text('Memoria'), findsOneWidget);
  });

  testWidgets('offers the key when the host rejects it', (tester) async {
    failure = AgentError.unauthorized;
    await launch(tester, hosts: [host('NAS')]);
    expect(find.textContaining('no acepta la clave'), findsOneWidget);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    await tester.tap(find.text('Autorizar este móvil'));
    await settle(tester);
    expect(find.text(key.installCommand), findsOneWidget);
  });

  testWidgets('another address does not inherit the trusted identity', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    await tester.tap(find.byTooltip('Opciones'));
    await settle(tester);
    await tester.tap(find.text('Editar'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'other.local');
    await tester.tap(find.text('Continuar'));
    await settle(tester);
    expect(find.text('¿Es tu equipo?'), findsOneWidget);
    expect(fleet.machines.single.host.address, 'nas.local');
  });

  testWidgets('reads disks and processes only while they are visible', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    int count(String operation) => agents.single.requests.where((r) => r['op'] == operation).length;
    expect((count('disks'), count('processes')), (0, 0));

    await tester.tap(find.text('CPU'));
    await settle(tester);
    expect(find.byType(LogicalCpus), findsOneWidget);
    await tester.tap(find.text('CPU'));
    await settle(tester);

    await tester.tap(find.text('Disco'));
    await settle(tester);
    expect(find.text('3 discos · 2 volúmenes'), findsOneWidget);
    expect(find.textContaining('Sin montar'), findsOneWidget);
    await tester.tap(find.text('Disco'));
    await settle(tester);
    final disks = count('disks');
    await tester.pump(const Duration(seconds: 40));
    expect(count('disks'), disks);

    await tester.tap(find.text('Procesos'));
    await settle(tester);
    expect(find.text('postgres'), findsOneWidget);
    await tester.tap(find.text('RAM'));
    await settle(tester);
    expect(tester.getTopLeft(find.text('nginx')).dy, lessThan(tester.getTopLeft(find.text('postgres')).dy));
    await tester.tap(find.text('Resumen'));
    await settle(tester);
    // An open section stays open, but is not read behind the process list.
    await tester.tap(find.text('Disco'));
    await settle(tester);
    await tester.tap(find.text('Procesos'));
    await settle(tester);
    final hidden = count('disks');
    await tester.pump(const Duration(seconds: 40));
    expect(count('disks'), hidden);
    await tester.tap(find.text('Resumen'));
    await settle(tester);
    expect(find.text('3 discos · 2 volúmenes'), findsOneWidget);
    final processes = count('processes');
    await tester.pump(const Duration(seconds: 40));
    expect(count('processes'), processes);
  });

  testWidgets('a new destination starts without the readings of the old one', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    final machine = fleet.machines.single;
    Host edited({String? name, String? address}) => Host(
      id: machine.host.id,
      name: name ?? machine.host.name,
      address: address ?? machine.host.address,
      user: machine.host.user,
      fingerprint: machine.host.fingerprint,
    );
    await fleet.save(edited(name: 'Otro nombre'));
    expect(machine.history.samples, isNotEmpty);
    failure = AgentError.unreachable;
    await fleet.save(edited(address: 'other.local'));
    expect((machine.lastSeen, machine.history.samples.length), (null, 0));
    await settle(tester);
    expect(machine.lastSeen, isNull);
  });

  testWidgets('disconnects in the background and returns', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    await tester.tap(find.text('Procesos'));
    await settle(tester);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 30));
    expect(agents.single.closed, isTrue);
    expect(agents, hasLength(1), reason: 'no reconnection in the background');
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(agents, hasLength(2));
    expect(fleet.online, 1);
  });

  testWidgets('old readings stay while a neutral mark turns until new ones arrive', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    expect(find.textContaining('Actualizado hace'), findsOneWidget);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    readClock = () => DateTime.now().add(const Duration(seconds: 130));
    // Nothing answers yet.
    silent = true;
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    final mark = find.descendant(of: find.byType(StatusMark), matching: find.byType(CircularProgressIndicator));
    expect(mark, findsOneWidget);
    expect(find.textContaining('Actualizando…'), findsOneWidget);
    expect(find.text('54%'), findsOneWidget);
    expect(find.textContaining('Actualizado hace 2 min'), findsOneWidget);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    expect(find.text('Memoria'), findsOneWidget);
    expect(find.text('Última lectura hace 2 min'), findsOneWidget);

    silent = false;
    // Let the unanswered request expire.
    await tester.pump(const Duration(seconds: 30));
    await fleet.refresh();
    await settle(tester);
    expect(fleet.online, 1);
    expect(mark, findsNothing);
  });

  testWidgets('a failed host keeps its readings, but not its processes', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    failure = AgentError.unauthorized;
    final machine = fleet.machines.single;
    agents.single.close();
    await fleet.refresh();
    await fleet.refresh();
    await settle(tester);
    expect((machine.condition, fleet.online), (Condition.offline, 0));
    expect(find.text('54%'), findsOneWidget);
    expect(find.textContaining('no acepta la clave de este móvil. Última lectura hace'), findsOneWidget);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    expect(find.text('Memoria'), findsOneWidget);
    expect(find.text('Autorizar este móvil'), findsOneWidget);
    await tester.tap(find.text('Procesos'));
    await settle(tester);
    expect(find.text('postgres'), findsNothing);
    expect(find.text('Desconectado'), findsOneWidget);
    await tester.tap(find.text('Resumen'));
    await settle(tester);
    failure = null;
    await tester.tap(find.text('Reintentar'));
    await settle(tester);
    expect(fleet.online, 1);
    expect(find.text('Reintentar'), findsNothing);
  });

  testWidgets('removes a host after asking', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    await tester.tap(find.byTooltip('Opciones'));
    await settle(tester);
    await tester.tap(find.text('Quitar'));
    await settle(tester);
    await tester.tap(find.text('Quitar').last);
    await settle(tester);
    expect(find.text('Tus equipos, en el móvil'), findsOneWidget);
    expect(agents.single.closed, isTrue);
  });

  testWidgets('ends a process only after confirming, and forces it only after asking', (tester) async {
    await launch(tester, hosts: [host('NAS')]);
    await tester.tap(find.text('NAS'));
    await settle(tester);
    await tester.tap(find.text('Procesos'));
    await settle(tester);
    List<Json> sent() => [
      for (final r in agents.single.requests)
        if (r['op'] == 'endProcess') {...r}..remove('id'),
    ];
    expect(find.byTooltip('Cerrar dockerd'), findsNothing);
    await tester.tap(find.byTooltip('Cerrar node'));
    await settle(tester);
    expect(find.textContaining('PID 901 en NAS'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    expect(sent(), isEmpty);

    await tester.tap(find.byTooltip('Cerrar node'));
    await settle(tester);
    processes = processesJson(asked: 'node');
    await tester.tap(find.text('Cerrar proceso'));
    await settle(tester);
    expect(sent(), [
      {'v': 1, 'op': 'endProcess', 'pid': 901, 'token': 'token-1'},
    ]);
    expect(find.textContaining('Se ha pedido a node'), findsOneWidget);

    await tester.tap(find.byTooltip('Forzar el cierre de node'));
    await settle(tester);
    await tester.tap(find.text('Forzar cierre'));
    await settle(tester);
    expect(sent().last, {'v': 1, 'op': 'endProcess', 'pid': 901, 'token': 'token-1', 'force': true});
  });

  testWidgets('a long press reorders the machines for good', (tester) async {
    await launch(tester, hosts: [host('Charlie'), host('Alpha'), host('Bravo')]);
    List<String> names(Fleet fleet) => [for (final machine in fleet.machines) machine.host.name];
    expect(names(fleet), ['Charlie', 'Alpha', 'Bravo']);
    final gesture = await tester.startGesture(tester.getCenter(find.text('Charlie')));
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, (tester.getCenter(find.text('Bravo')).dy - 80) / 10 + 8));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await settle(tester);
    expect(names(fleet), ['Alpha', 'Bravo', 'Charlie']);
    expect(find.text('Memoria'), findsNothing, reason: 'dragging does not open the machine');
    expect(names(await Fleet.load(key: key)), ['Alpha', 'Bravo', 'Charlie']);
  });

  for (final (name, size, scale) in [
    ('a small phone with large text', const Size(320, 568), 2.0),
    ('a phone in landscape', const Size(844, 390), 1.0),
    ('a tablet', const Size(1024, 1366), 1.0),
  ]) {
    testWidgets('fits $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await launch(tester, hosts: [host('A build server with a very long name')], size: size);
      await tester.tap(find.textContaining('A build server'));
      await settle(tester);
      await tester.tap(find.text('CPU'));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Disco'), 200, scrollable: _vertical);
      await tester.ensureVisible(find.text('Disco'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      await tester.tap(find.text('Disco'));
      await settle(tester);
      await tester.scrollUntilVisible(find.textContaining('Pérdida'), 200, scrollable: _vertical);
      await tester.tap(find.text('Procesos'));
      await settle(tester);
      expect(find.text('postgres'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

final _vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

/// The app refreshes forever, so pumpAndSettle would never end.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
