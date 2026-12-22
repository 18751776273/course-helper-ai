import 'dart:async';
import 'dart:isolate';

import 'lesson_link.dart';

/// Owns just the persistent classroom socket inside the foreground engine.
/// No account list, cookies or AI key need to cross the engine boundary.
class LessonSocketHost {
  final _commands = ReceivePort();
  SendPort get port => _commands.sendPort;
  LessonLink? _current;
  SendPort? _client;

  LessonSocketHost() {
    _commands.listen((message) {
      if (message is SendPort) {
        if (_client == message) _release();
      } else if (message is Map) {
        unawaited(_open(message));
      }
    });
  }

  void _release() {
    _current?.close();
    _current = null;
    _client?.send(false);
    _client = null;
  }

  Future<void> _open(Map request) async {
    _release();
    final client = _client = request['reply'] as SendPort;
    final link = _current = LessonLink();
    final ok = await link.open(
      url: request['url'] as String,
      user: request['user'] as String,
      token: request['token'] as String,
      lesson: request['lesson'] as String,
      event: (data) {
        if (_current == link) client.send(data);
      },
      disconnected: () {
        if (_current == link) _release();
      },
    );
    if (_current != link) return;
    if (ok) {
      client.send(true);
    } else {
      _release();
    }
  }

  void dispose() {
    _commands.close();
    _release();
  }
}

/// Every open has a dedicated reply port, so late events and close requests
/// from a previous classroom cannot affect a new connection.
class ServiceLessonLink implements LessonLink {
  ServiceLessonLink(this._host);
  final SendPort _host;
  final _reply = ReceivePort();
  final _handshake = Completer<bool>();
  bool _closed = false;
  bool _ready = false;
  @override
  bool get ready => _ready && !_closed;

  @override
  Future<bool> open({
    required String url,
    required String user,
    required String token,
    required String lesson,
    required void Function(Map<String, dynamic>) event,
    required void Function() disconnected,
  }) async {
    if (_closed) return false;
    _reply.listen((message) {
      if (_closed) return;
      if (message is Map) {
        event(Map<String, dynamic>.from(message));
      } else if (message == true) {
        _ready = true;
        _handshake.complete(true);
      } else {
        final wasReady = ready;
        close();
        if (wasReady) disconnected();
      }
    });
    _host.send({
      'reply': _reply.sendPort,
      'url': url,
      'user': user,
      'token': token,
      'lesson': lesson,
    });
    final ok = await _handshake.future.timeout(
      const Duration(seconds: 9),
      onTimeout: () => false,
    );
    if (!ok) close();
    return ok && ready;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _host.send(_reply.sendPort);
    _reply.close();
    if (!_handshake.isCompleted) _handshake.complete(false);
  }
}
