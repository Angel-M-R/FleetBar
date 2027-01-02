import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'readings.dart';

enum AgentError implements Exception {
  unreachable('No se puede llegar al equipo. Comprueba la dirección, el puerto y la red o la VPN.', 15),
  unverified('Falta confirmar la identidad de este equipo.', 60),
  identityChanged('La identidad SSH del equipo ha cambiado. No se ha enviado ningún dato.', 60),
  unauthorized('El equipo no acepta la clave de este móvil.', 60),
  setup('Falta el agente de FleetBar en este equipo.', 60),
  unavailable('El agente no está disponible.', 15),
  processChanged('El proceso ya había terminado o ha cambiado.', 15),
  processProtected('El agente no puede cerrar este proceso.', 15),
  invalidResponse('El agente envió datos que no se pueden leer.', 15),
  network('Se ha perdido la conexión con el agente.', 15);

  const AgentError(this.message, this.retrySeconds);
  final String message;
  final int retrySeconds;
}

enum Operation {
  sample(5),
  processes(8),
  disks(8),
  endProcess(5);

  const Operation(this.seconds);
  final int seconds;
}

/// A running `fleetbar-agent stdio`, whatever carries its two pipes.
abstract interface class AgentChannel {
  Stream<List<int>> get output;

  /// Known once the remote command ends.
  Future<int?> get exitCode;
  void write(List<int> data);
  void close();
}

class _Pending {
  _Pending(this.operation, this.timer);
  final Operation operation;
  final Timer timer;
  final reply = Completer<Json>();
}

/// One connection per host. Replies are matched by ID and may arrive in any
/// order. The next request reconnects after a failure.
class AgentSession {
  AgentSession(this._open);

  static const _maxFrame = 128 * 1024;
  final Future<AgentChannel> Function() _open;
  Future<void>? _opening;
  AgentChannel? _channel;
  StreamSubscription<List<int>>? _output;
  final _pending = <int, _Pending>{};
  // A canceled scan still has exactly one reply on the pipe.
  final _canceled = <int>{};
  final _buffer = BytesBuilder(copy: false);
  int _generation = 0;
  int _id = 0;
  bool _answered = false;

  Future<Json> request(Operation operation, [Json target = const {}]) async {
    await (_opening ??= _start());
    final channel = _channel;
    if (channel == null) throw AgentError.network;
    for (final call in _pending.values) {
      if (call.operation != operation) continue;
      // A read can be shared, but never answer for a different process.
      if (operation == Operation.endProcess) throw AgentError.unavailable;
      return call.reply.future;
    }
    if (_canceled.length >= 32) throw AgentError.unavailable;
    do {
      _id = _id == 0xffffffff ? 1 : _id + 1;
    } while (_pending.containsKey(_id) || _canceled.contains(_id));
    final call = _Pending(
      operation,
      Timer(Duration(seconds: operation.seconds), () => _finish(AgentError.unavailable)),
    );
    _pending[_id] = call;
    _send(channel, _id, operation.name, target);
    return call.reply.future;
  }

  /// Stops an unfinished scan on the host without touching other requests.
  void cancelDisks() {
    for (final MapEntry(key: id, value: call) in _pending.entries) {
      if (call.operation != Operation.disks) continue;
      _pending.remove(id);
      call.timer.cancel();
      call.reply.completeError(AgentError.unavailable);
      _canceled.add(id);
      _send(_channel!, id, 'cancelDisks');
      return;
    }
  }

  void close() => _finish(AgentError.network);

  void _send(AgentChannel channel, int id, String operation, [Json target = const {}]) {
    try {
      channel.write(utf8.encode('${jsonEncode({'v': 1, 'id': id, 'op': operation, ...target})}\n'));
    } catch (_) {
      // The transport can close between two reads of its state.
      _finish(AgentError.network);
    }
  }

  Future<void> _start() async {
    final token = ++_generation;
    final AgentChannel channel;
    try {
      channel = await _open();
    } catch (_) {
      if (token == _generation) _opening = null;
      rethrow;
    }
    if (token != _generation) {
      channel.close();
      throw AgentError.network;
    }
    _channel = channel;
    _answered = false;
    _output = channel.output.listen(
      _receive,
      onError: (_) => _finish(AgentError.network),
      onDone: () async {
        final code = await channel.exitCode.timeout(const Duration(seconds: 2), onTimeout: () => null);
        if (token != _generation) return;
        final absent = !_answered && (code == 126 || code == 127);
        _finish(absent ? AgentError.setup : AgentError.network);
      },
    );
  }

  void _receive(List<int> chunk) {
    var start = 0;
    for (var end = chunk.indexOf(10); end >= 0; end = chunk.indexOf(10, start)) {
      _buffer.add(chunk.sublist(start, end));
      start = end + 1;
      if (_buffer.length > _maxFrame || !_handle(_buffer.takeBytes())) {
        _finish(AgentError.invalidResponse);
        return;
      }
    }
    _buffer.add(chunk.sublist(start));
    if (_buffer.length > _maxFrame) _finish(AgentError.invalidResponse);
  }

  bool _handle(Uint8List frame) {
    final Object? reply;
    try {
      reply = jsonDecode(utf8.decode(frame));
    } on FormatException {
      return false;
    }
    if (reply is! Json || reply['v'] != 1) return false;
    _answered = true;
    if (_canceled.remove(reply['id'])) return true;
    final call = _pending.remove(reply['id']);
    if (call == null) return false;
    call.timer.cancel();
    final result = reply['result'];
    if (reply['error'] != null) {
      call.reply.completeError(switch (reply['error']) {
        'changed' => AgentError.processChanged,
        'protected' => AgentError.processProtected,
        _ => AgentError.unavailable,
      });
    } else if (result is Json) {
      call.reply.complete(result);
    } else {
      call.reply.completeError(AgentError.invalidResponse);
    }
    return true;
  }

  void _finish(AgentError error) {
    _generation++;
    _opening = null;
    _output?.cancel();
    _output = null;
    _channel?.close();
    _channel = null;
    _buffer.clear();
    _canceled.clear();
    final calls = _pending.values.toList();
    _pending.clear();
    for (final call in calls) {
      call.timer.cancel();
      call.reply.completeError(error);
    }
  }
}
