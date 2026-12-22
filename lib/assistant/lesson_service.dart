import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'service_link.dart';

@pragma('vm:entry-point')
void _startForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_LessonHandler());
}

class _LessonHandler extends TaskHandler {
  final _host = LessonSocketHost();

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain(_host.port);
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _host.dispose();
    FlutterForegroundTask.sendDataToMain({
      'ended': _host.port,
      'timeout': isTimeout,
    });
  }
}

class LessonService {
  static Future<void> _queue = Future.value();
  static SendPort? _host;
  static Completer<SendPort>? _starting;
  static void Function(String)? _ended;
  static bool _initialized = false;

  static void _receive(Object data) {
    final pending = _starting;
    if (data is SendPort && pending != null && !pending.isCompleted) {
      _host = data;
      pending.complete(data);
    } else if (data is Map && _host != null && data['ended'] == _host) {
      _host = null;
      _ended?.call(
        data['timeout'] == true ? '系统后台运行时间已到，请回到应用重新开始' : '后台服务已停止，请重新开始监听',
      );
    }
  }

  static Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // Ordinary presentation mode still owns its own presentation websocket.
  static void start() {
    if (!Platform.isAndroid) return;
    _enqueue(() => _start(monitor: false));
  }

  static Future<SendPort> startMonitor(void Function(String) ended) =>
      _enqueue(() async {
        final port = await _start(monitor: true);
        if (_host != port) throw StateError('Service stopped during startup');
        _ended = ended;
        return port;
      });

  static void stop() {
    if (!Platform.isAndroid) return;
    _enqueue(_stop);
  }

  static Future<bool> ensureNotifications() async {
    if (!Platform.isAndroid) return true;
    try {
      var permission =
          await FlutterForegroundTask.checkNotificationPermission();
      if (permission == NotificationPermission.denied) {
        permission =
            await FlutterForegroundTask.requestNotificationPermission();
      }
      return permission == NotificationPermission.granted;
    } catch (_) {
      return false;
    }
  }

  static Future<SendPort> _start({required bool monitor}) async {
    if (!_initialized) {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.addTaskDataCallback(_receive);
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'websocket_service',
          channelName: '课堂连接',
          channelDescription: '后台监听或普通课堂运行期间显示',
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWakeLock: true,
          allowWifiLock: true,
          allowAutoRestart: false,
          // Keep stopWithTask in AndroidManifest only. Plugin 10.0.0's
          // runtime flag stops the service on Activity.onPause (Home).
        ),
      );
      _initialized = true;
    }
    await _stop();
    final ready = _starting = Completer<SendPort>();
    try {
      final result = await FlutterForegroundTask.startService(
        notificationTitle: '课程助手 AI',
        notificationText: monitor ? '后台监听已开启 · 在答题页查看连接状态' : '课堂连接服务运行中',
        callback: _startForegroundCallback,
      );
      if (result is ServiceRequestFailure) throw result.error;
      return await ready.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      await _stop();
      rethrow;
    } finally {
      _starting = null;
    }
  }

  static Future<void> _stop() async {
    _ended = null;
    _host = null;
    if (await FlutterForegroundTask.isRunningService) {
      final result = await FlutterForegroundTask.stopService();
      if (result is ServiceRequestFailure) throw result.error;
    }
  }
}
