import 'dart:convert';

import 'package:fleetbar/core/session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_agent.dart';

void main() {
  late FakeAgent agent;
  late AgentSession session;
  var opened = 0;

  setUp(() {
    opened = 0;
    session = AgentSession(() async {
      opened++;
      return agent = FakeAgent();
    });
  });
  tearDown(() => session.close());

  Matcher fails(AgentError error) => throwsA(error);

  test('matches fragmented and reordered replies by ID', () async {
    final sample = session.request(Operation.sample);
    final processes = session.request(Operation.processes);
    await pumpEventQueue();
    expect(opened, 1);
    expect(agent.requests, [
      {'v': 1, 'id': 1, 'op': 'sample'},
      {'v': 1, 'id': 2, 'op': 'processes'},
    ]);
    agent.send('{"v":1,"id":2,"result":{"a":"ñ"}}\n{"v":1,"id"');
    agent.send(':1,"result":{"b":2}}\n');
    expect(await processes, {'a': 'ñ'});
    expect(await sample, {'b': 2});
  });

  test('joins characters split between two packets', () async {
    final sample = session.request(Operation.sample);
    await pumpEventQueue();
    final frame = utf8.encode('{"v":1,"id":1,"result":{"a":"ñ"}}\n');
    final middle = frame.indexOf(0xc3) + 1;
    agent
      ..sendBytes(frame.sublist(0, middle))
      ..sendBytes(frame.sublist(middle));
    expect(await sample, {'a': 'ñ'});
  });

  test('shares a request that is already in flight', () async {
    final both = Future.wait([session.request(Operation.sample), session.request(Operation.sample)]);
    await pumpEventQueue();
    expect(agent.requests, hasLength(1));
    agent.reply(1, {'a': 1});
    expect(await both, hasLength(2));
  });

  test('a canceled scan discards its late reply and can reopen', () async {
    final first = expectLater(session.request(Operation.disks), fails(AgentError.unavailable));
    await pumpEventQueue();
    session.cancelDisks();
    await first;
    final second = session.request(Operation.disks);
    await pumpEventQueue();
    expect(agent.requests.map((r) => (r['id'], r['op'])), [(1, 'disks'), (1, 'cancelDisks'), (2, 'disks')]);
    agent
      ..reply(1, {'old': true})
      ..reply(2, {'new': true});
    expect(await second, {'new': true});
  });

  test('rejects unknown IDs, other versions, garbage and oversized frames', () async {
    for (final text in [
      '{"v":1,"id":9,"result":{}}\n',
      '{"v":2,"id":1,"result":{}}\n',
      'Welcome!\n',
      '[]\n',
      'x' * (128 * 1024 + 1),
    ]) {
      final reply = expectLater(
        AgentSession(() async => agent = FakeAgent()).request(Operation.sample),
        fails(AgentError.invalidResponse),
      );
      await pumpEventQueue();
      agent.send(text);
      await reply;
      expect(agent.closed, isTrue);
    }
  });

  test('distinguishes a missing agent from a lost connection', () async {
    for (final (code, error) in [(127, AgentError.setup), (126, AgentError.setup), (1, AgentError.network)]) {
      final reply = expectLater(session.request(Operation.sample), fails(error));
      await pumpEventQueue();
      await agent.exit(code);
      await reply;
    }
    expect(opened, 3, reason: 'the next request reconnects');
  });

  test('an agent error only affects its request', () async {
    final disks = expectLater(session.request(Operation.disks), fails(AgentError.unavailable));
    final sample = session.request(Operation.sample);
    await pumpEventQueue();
    agent.send('{"v":1,"id":1,"error":"busy"}\n');
    await disks;
    agent.reply(2, {'a': 1});
    expect(await sample, {'a': 1});
    expect(agent.closed, isFalse);
  });

  test('reconnects after the transport refuses a write', () async {
    final first = session.request(Operation.sample);
    await pumpEventQueue();
    agent.reply(1, {'a': 1});
    await first;
    agent.broken = true;
    await expectLater(session.request(Operation.sample), fails(AgentError.network));
    final second = session.request(Operation.sample);
    await pumpEventQueue();
    agent.reply(3, {'a': 2});
    expect(await second, {'a': 2});
    expect(opened, 2);
  });

  test('closing while connecting never leaves a connection open', () async {
    final reply = expectLater(session.request(Operation.sample), fails(AgentError.network));
    session.close();
    await reply;
    expect(agent.closed, isTrue);
  });
}
