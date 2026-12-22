import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A single authenticated lesson connection. It never requests or paints slides.
class LessonLink {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  WebSocket? _socket;
  bool _closed = false;
  final _hello = Completer<bool>();
  bool get ready =>
      !_closed && _socket?.readyState == WebSocket.open && _hello.isCompleted;

  Future<bool> open({
    required String url,
    required String user,
    required String token,
    required String lesson,
    required void Function(Map<String, dynamic>) event,
    required void Function() disconnected,
  }) async {
    void lost() {
      if (_closed) return;
      final accepted = ready || _hello.isCompleted;
      close();
      if (accepted) disconnected();
    }

    Future<bool> connect() async {
      final ws = await WebSocket.connect(url, customClient: _client);
      if (_closed) {
        unawaited(ws.close());
        return false;
      }
      _socket = ws;
      ws.pingInterval = const Duration(seconds: 25);
      ws.listen(
        (raw) {
          if (_closed || raw is! String) return;
          dynamic payload;
          try {
            payload = jsonDecode(raw);
          } on FormatException {
            return;
          }
          if (payload is! Map<String, dynamic>) return;
          if (!_hello.isCompleted) {
            if (payload['op'] == 'error') {
              close();
              return;
            }
            if (payload['op'] != 'hello') return;
            if (payload['message'] == 'lesson finished') {
              event(payload);
              close();
              return;
            }
            if ((payload['code'] != null &&
                    payload['code'].toString() != '0') ||
                (payload['lessonid'] != null &&
                    payload['lessonid'].toString() != lesson) ||
                (payload['userid'] != null &&
                    payload['userid'].toString() != user)) {
              close();
              return;
            }
            _hello.complete(true);
          }
          event(payload);
        },
        onDone: lost,
        onError: (Object _) => lost(),
        cancelOnError: true,
      );
      ws.add(
        jsonEncode({
          'op': 'hello',
          'role': 'student',
          'userid': user,
          'auth': token,
          'lessonid': lesson,
        }),
      );
      return _hello.future;
    }

    try {
      if (_closed || token.isEmpty) return false;
      final ok = await connect().timeout(const Duration(seconds: 6));
      return ok && ready;
    } catch (_) {
      close();
      return false;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    if (!_hello.isCompleted) _hello.complete(false);
    final ws = _socket;
    if (ws != null) {
      unawaited(
        ws.close(WebSocketStatus.normalClosure).catchError((_) => null),
      );
    }
    _client.close(force: true);
  }
}
