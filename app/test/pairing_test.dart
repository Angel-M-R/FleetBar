import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fleetbar/core/fleet.dart';
import 'package:fleetbar/core/host.dart';
import 'package:fleetbar/core/pairing.dart';
import 'package:fleetbar/core/readings.dart';
import 'package:fleetbar/core/session.dart';
import 'package:fleetbar/core/ssh.dart';
import 'package:fleetbar/ui/app.dart';
import 'package:fleetbar/ui/host_screen.dart';
import 'package:fleetbar/ui/scan_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_agent.dart';

final _secret = Uint8List.fromList([for (var i = 0; i < 32; i++) i]);
const _encoded = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';
final _print = 'SHA256:${'a' * 43}';

Json _host({String name = 'NAS', String address = 'nas.lan', List<String>? fingerprints}) => {
  'name': name, 'address': address, 'port': 22, 'user': 'ana', //
  'fingerprints': fingerprints ?? [_print],
};

/// Answers like the Mac, or hangs up when there is nothing to say.
Future<(Invitation, Future<Json>)> _mac(Json? reply, {PairingSender sender = PairingSender.mac}) async {
  final server = await ServerSocket.bind('127.0.0.1', 0);
  final request = Completer<Json>();
  server.listen((socket) {
    final buffer = BytesBuilder();
    socket.listen((chunk) {
      buffer.add(chunk);
      final bytes = buffer.toBytes();
      if (bytes.length < 4 || bytes.length < 4 + ByteData.sublistView(bytes).getUint32(0)) return;
      request.complete(jsonDecode(utf8.decode(openPairing(bytes.sublist(4), PairingSender.phone, _secret))) as Json);
      server.close();
      if (reply != null) {
        final body = sealPairing(utf8.encode(jsonEncode(reply)), sender, _secret);
        socket.add((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List());
        socket.add(body);
      }
      socket.close();
    }, onError: (_) {});
  });
  return (Invitation.parse('FLEETBAR1 ${server.port} $_encoded 127.0.0.1')!, request.future);
}

Matcher _fails(PairingError error) => throwsA(error);

void main() {
  const live = String.fromEnvironment('PAIRING_CODE');

  test('messages match the Mac app and cannot be reflected', () {
    // The Mac app checks the same bytes in PairingTests.swift.
    final data = base64Decode('BwcHBwcHBwcHBwcHdEjIPQJq9c7k0NAz9jiYudy4VFbcnevbPYDTWix0Agh2');
    expect(utf8.decode(openPairing(data, PairingSender.phone, _secret)), '{"name":"Móvil"}');
    expect(() => openPairing(data, PairingSender.mac, _secret), _fails(PairingError.invalid));
    expect(() => openPairing(data, PairingSender.phone, Uint8List(32)), _fails(PairingError.invalid));
    expect(() => openPairing(Uint8List(5), PairingSender.phone, _secret), _fails(PairingError.invalid));
  });

  test('only FleetBar codes are followed', () {
    final code = Invitation.parse('FLEETBAR1 50123 $_encoded 100.64.0.1 192.168.1.2')!;
    expect(code.port, 50123);
    expect(code.addresses, ['100.64.0.1', '192.168.1.2']);
    expect(code.secret, _secret);
    for (final other in [
      '', 'https://example.com', 'FLEETBAR2 50123 $_encoded 100.64.0.1', 'FLEETBAR1 50123 $_encoded',
      'FLEETBAR1 0 $_encoded 100.64.0.1', 'FLEETBAR1 50123 short 100.64.0.1',
      'FLEETBAR1 50123 $_encoded example.com', 'FLEETBAR1 50123 *** 100.64.0.1', //
    ]) {
      expect(Invitation.parse(other), isNull, reason: other);
    }
  });

  test('sends only the name and public key', () async {
    final (code, request) = await _mac({
      'denied': false,
      'hosts': [_host(name: ' N\u202eAS\n')],
      'failed': ['VPS'],
    });
    var waiting = false;
    final result = await Pairing(code)
        .run(name: 'Pixel', publicKey: 'ssh-ed25519 AAAA', onWaiting: () => waiting = true);
    expect(await request, {'name': 'Pixel', 'key': 'ssh-ed25519 AAAA'});
    expect(waiting, isTrue);
    expect(result.hosts.single.host.name, 'N AS');
    expect(result.failed, ['VPS']);
  });

  test('explains every way to fail', () async {
    Future<PairingResult> pair(Json? reply, {PairingSender sender = PairingSender.mac}) async =>
        Pairing((await _mac(reply, sender: sender)).$1).run(name: 'Pixel', publicKey: '');
    await expectLater(pair({'denied': true, 'hosts': [], 'failed': []}), _fails(PairingError.denied));
    await expectLater(pair(null), _fails(PairingError.closed));
    await expectLater(pair({'hosts': [], 'failed': []}, sender: PairingSender.phone), _fails(PairingError.invalid));
    for (final bad in [
      _host(address: 'a b'), _host(address: '-oProxyCommand=x'), _host(fingerprints: []),
      _host(fingerprints: ['MD5:x']), {..._host(), 'user': 'a b'}, {..._host(), 'port': 0}, {'name': 'NAS'}, //
    ]) {
      await expectLater(
        pair({
          'hosts': [bad],
          'failed': [],
        }),
        _fails(PairingError.invalid),
        reason: '$bad',
      );
    }
    final closed = await ServerSocket.bind('127.0.0.1', 0);
    final code = Invitation.parse('FLEETBAR1 ${closed.port} $_encoded 127.0.0.1')!;
    await closed.close();
    await expectLater(Pairing(code).run(name: '', publicKey: ''), _fails(PairingError.unreachable));
  });

  test('trusts only an identity that the Mac verified', () async {
    final other = 'SHA256:${'b' * 43}', unknown = 'SHA256:${'c' * 43}';
    final paired = PairedHost.fromJson(_host(fingerprints: [_print, other]));
    expect((await paired.verified((_) async => other)).fingerprint, other);
    expect((await paired.verified((_) async => unknown)).fingerprint, isNull);
    expect((await paired.verified((_) async => throw AgentError.unreachable)).fingerprint, _print);
  });

  testWidgets('a scan adds every host, and a second one changes nothing else', (tester) async {
    SharedPreferences.setMockInitialValues({});
    fingerprintReader = (_) async => _print;
    late ValueChanged<String> scan;
    final original = scannerBuilder;
    scannerBuilder = (onCode) {
      scan = onCode;
      return const Placeholder();
    };
    addTearDown(() {
      scannerBuilder = original;
      fingerprintReader = readFingerprint;
    });
    final fleet = await Fleet.load(
      key: PhoneKey.generate(),
      open: (_, _) async => FakeAgent(respond: demo),
    );
    await tester.pumpWidget(FleetBarApp(fleet: fleet));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> read(Json? reply) => tester.runAsync(() async {
      final (code, _) = await _mac(reply);
      scan('FLEETBAR1 ${code.port} $_encoded 127.0.0.1');
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });

    await tester.tap(find.text('Escanear desde el Mac'));
    await settle();
    scan('https://example.com');
    await settle();
    expect(find.textContaining('no es de FleetBar'), findsOneWidget);
    await tester.tap(find.text('Escanear otra vez'));
    await settle();
    await read({'denied': true});
    await settle();
    expect(find.text('Se ha rechazado en el Mac.'), findsOneWidget);
    expect(fleet.machines, isEmpty);
    await tester.tap(find.text('Escanear otra vez'));
    await settle();
    final reply = {
      'hosts': [_host(), _host(name: 'VPS', address: '203.0.113.5')],
      'failed': ['Torre'],
    };
    await read(reply);
    await settle();
    expect(find.text('2 equipos añadidos. No se pudo con Torre.'), findsOneWidget);
    expect([for (final machine in fleet.machines) machine.host.name], ['NAS', 'VPS']);
    expect(fleet.machines.every((machine) => machine.host.fingerprint == _print), isTrue);

    await fleet.adopt([PairedHost.fromJson(_host(name: 'Renamed on the Mac'))], fingerprintReader);
    expect([for (final machine in fleet.machines) machine.host.name], ['NAS', 'VPS']);
    await tester.pumpWidget(const SizedBox());
  });

  test('pairs with a real Mac and reads the host it authorized', skip: live.isEmpty, () async {
    final key = PhoneKey.generate();
    final result = await Pairing(Invitation.parse(live)!).run(name: 'Test phone', publicKey: key.publicKey);
    final Host host = await result.hosts.single.verified(readFingerprint);
    expect(host.fingerprint, isNotNull);
    final session = AgentSession(() => openAgent(host, key));
    final sample = Sample.fromJson(await session.request(Operation.sample), DateTime.now());
    expect(sample.cpu, isNotNull);
    session.close();
  });
}
