import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import '../models/user.dart';
import 'answer_source.dart';
import 'deepseek.dart';
import 'lesson_link.dart';
import 'lesson_service.dart';
import 'service_link.dart';

enum Receipt { pending, sending, success, failed, skipped }

class AccountReceipt {
  final User user;
  Receipt state = Receipt.pending;
  String reason = '';
  AccountReceipt(this.user);
}

class AnswerEntry {
  DateTime at = DateTime.now();
  String message;
  final accounts = <AccountReceipt>[];
  AnswerEntry(this.message);
}

final answerMonitor = AnswerMonitor(AnswerSource());

class AnswerMonitor extends ChangeNotifier {
  AnswerMonitor(
    this.source, {
    this.gap = const Duration(seconds: 2),
    this.useService = true,
  });
  final AnswerSource source;
  final Duration gap;
  final bool useService;
  final entries = <AnswerEntry>[];
  final _claimed = <String>{};
  bool _active = false;
  bool get running => _active;
  int _epoch = 0;
  String _identity = '', _lesson = '', _presentation = '', _problem = '';
  String? _lastState;
  LessonLink? _listener, _temporary;
  Timer? _retry, _health, _expiry;
  CancelToken? _job;
  DateTime? _until;
  AnswerEntry? _entry;
  int _failures = 0;
  SendPort? _host;
  AppLifecycleListener? _iosLifecycle;
  bool _serviceRequested = false;
  final _finished = <String>{};

  AnswerEntry _log(String message) {
    final entry = AnswerEntry(message);
    entries.insert(0, entry);
    if (entries.length > 100) entries.removeLast();
    notifyListeners();
    return entry;
  }

  void _state(String message) {
    if (_lastState == message) return;
    _lastState = message;
    _log(message);
  }

  bool _valid(int epoch) =>
      _active && epoch == _epoch && source.identity == _identity;
  void _interrupt(String reason) {
    _expiry?.cancel();
    _job?.cancel();
    _job = null;
    _temporary?.close();
    _temporary = null;
    final row = _entry;
    if (row != null) {
      if (row.accounts.isEmpty) {
        row.message = reason;
      }
      for (final a in row.accounts) {
        if (a.state == Receipt.pending || a.state == Receipt.sending) {
          a.state = Receipt.skipped;
          a.reason = reason;
        }
      }
    }
    _entry = null;
    _until = null;
    _problem = '';
  }

  void stop([String reason = '已停止监听']) {
    if (!_active) return;
    _active = false;
    _epoch++;
    _health?.cancel();
    _iosLifecycle?.dispose();
    _iosLifecycle = null;
    _retry?.cancel();
    _interrupt(reason);
    _listener?.close();
    _listener = null;
    _host = null;
    if (_serviceRequested) LessonService.stop();
    _serviceRequested = false;
    _state(reason);
  }

  Future<void> start() async {
    if (_active) return;
    _lastState = null;
    if (source.primary == null) {
      _state('请在「账号」切换至雨课堂并登录');
      return;
    }
    if (!source.enabled) {
      _state('请在「课程」右上角的 AI 助手中开启自动解析');
      return;
    }
    _active = true;
    final epoch = ++_epoch;
    _identity = source.identity;
    _lesson = '';
    _presentation = '';
    _failures = 0;
    if (useService && Platform.isIOS) {
      _iosLifecycle = AppLifecycleListener(onPause: () {
        if (_valid(epoch)) stop('iOS 已切到后台，返回后请重新开始监听');
      });
      _log('iOS 监听期间请保持应用在前台并保持亮屏');
    }
    _state('正在查找课堂');
    _health = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_valid(epoch) || !source.enabled) {
        stop('账号、服务器或 AI 设置已变更，请重新开始');
      }
    });
    try {
      if (!await source.configured()) {
        if (_valid(epoch)) stop('请先在「课程」的 AI 助手中设置密钥');
        return;
      }
      if (!_valid(epoch)) return;
      if (useService && Platform.isAndroid) {
        _state('正在启动后台监听');
        final notified = await LessonService.ensureNotifications();
        if (!_valid(epoch)) return;
        if (!notified) {
          _log('通知未开启，系统可能冻结连接。请在应用详情允许通知，并在耗电管理中允许后台运行');
        }
        _serviceRequested = true;
        try {
          final host = await LessonService.startMonitor((reason) {
            if (_valid(epoch)) stop(reason);
          });
          if (!_valid(epoch)) return;
          _host = host;
        } catch (_) {
          if (_valid(epoch)) stop('后台服务未能启动，请保持应用在前台并重试');
          return;
        }
      }
      await _find(epoch);
    } catch (_) {
      if (_valid(epoch)) stop('启动失败，请检查密钥与登录状态');
    }
  }

  void _again(int epoch, int seconds) {
    _retry?.cancel();
    _retry = Timer(Duration(seconds: seconds), () => _find(epoch));
  }

  Future<void> _find(int epoch) async {
    if (!_valid(epoch) || _listener != null) return;
    try {
      final ids = (await source.lessons())
          .where((id) => !_finished.contains(id))
          .toList();
      if (!_valid(epoch)) return;
      if (ids.length != 1) {
        _state(ids.isEmpty ? '正在等待开课' : '同时有多堂课，等待唯一匹配');
        _again(epoch, 8);
        return;
      }
      _lesson = ids.single;
      _presentation = '';
      final leader = source.primary!;
      await source.prepare(leader, _lesson);
      if (!_valid(epoch)) return;
      final host = _host;
      final link = _listener = host == null
          ? source.createLink()
          : ServiceLessonLink(host);
      final stable = Stopwatch();
      void lost() {
        if (!_valid(epoch) || _listener != link) return;
        link.close();
        _listener = null;
        _interrupt('监听中断');
        if (stable.elapsed >= const Duration(seconds: 60)) _failures = 0;
        final delay = [2, 4, 8, 16, 30][(_failures++).clamp(0, 4)];
        _state('连接中断，$delay 秒后重连');
        if (_failures == 3) {
          _log('连接频繁中断，请检查网络。若仅切到后台时断开，请在应用详情开启通知，并在耗电管理中选「完全允许后台行为」');
        }
        _again(epoch, delay);
      }

      final ok = await source.connect(link, leader, _lesson, (data) {
        if (_valid(epoch) && _listener == link) _event(epoch, data);
      }, lost);
      if (!_valid(epoch) || _listener != link) {
        link.close();
        return;
      }
      if (!ok) {
        lost();
        return;
      }
      stable.start();
      _state('正在监听 · ${leader.name}${source.submit ? '' : ' · 不自动提交'}');
    } on AssistantError catch (e) {
      if (!_valid(epoch)) return;
      if (e.message == '需先扫码签到') {
        stop('请先在「课程」扫码签到后再开始');
        return;
      }
      _state(e.message);
      _again(epoch, 12);
    } catch (_) {
      if (!_valid(epoch)) return;
      _listener?.close();
      _listener = null;
      _state('未能连接课堂，正在重试');
      _again(epoch, 10);
    }
  }

  void _event(int epoch, Map<String, dynamic> data) {
    final op = data['op'];
    if (op == 'lessonfinished' || data['message'] == 'lesson finished') {
      _finished.add(_lesson);
      _listener?.close();
      _listener = null;
      _interrupt('已下课');
      _state('已下课，等待下一堂课');
      _again(epoch, 8);
      return;
    }
    final p = data['problem'];
    final id = p is Map ? (p['prob'] ?? p['sid'])?.toString() : null;
    if (op == 'lockproblem' || op == 'finishproblem' || op == 'showfinished') {
      if (id == null || id == _problem) {
        _interrupt('答题结束');
        notifyListeners();
      }
      return;
    }
    if (op == 'extendtime' &&
        _until != null &&
        (id == null || id == _problem)) {
      final extra = int.tryParse((p?['extend']).toString()) ?? 0;
      if (extra > 0) _deadline(_until!.add(Duration(seconds: extra)));
      return;
    }
    if (op == 'hello' || op == 'showpresentation') {
      final timeline = data['timeline'];
      final events = timeline is List
          ? timeline.whereType<Map>().toList()
          : <Map>[];
      final lastSlide = events.reversed
          .where((e) => e['type'] == 'slide')
          .firstOrNull;
      final pres = (data['presentation'] ?? lastSlide?['pres'])?.toString();
      if (pres != null && pres != _presentation) {
        _interrupt('已更换课件');
        _presentation = pres;
      }
      // After reconnect, recover only a timed question known to still be open.
      final latest = events.reversed
          .where((e) => e['type'] == 'problem')
          .firstOrNull;
      if (latest != null && latest['prob'] != null && _problem.isEmpty) {
        final until = expiry(latest);
        if (until != null &&
            until.isAfter(DateTime.now()) &&
            (latest['pres'] == null ||
                latest['pres'].toString() == _presentation)) {
          _begin(epoch, latest['prob'].toString(), _presentation, until);
        }
      }
    } else if (op == 'unlockproblem' && id != null && id.isNotEmpty) {
      final pres = (p['pres'] ?? data['presentation'] ?? _presentation)
          .toString();
      _begin(epoch, id, pres, expiry(p, live: true));
    }
  }

  static DateTime? expiry(Map event, {bool live = false}) {
    final seconds = int.tryParse(event['limit'].toString()) ?? 0;
    if (seconds <= 0) return null;
    final raw = int.tryParse(event['dt'].toString()) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final stamp = raw > 1000000000000
        ? raw
        : raw > 1000000000
        ? raw * 1000
        : 0;
    if ((stamp == 0 || stamp > now + 5000) && !live) return null;
    final base = stamp == 0 || stamp > now ? now : stamp;
    return DateTime.fromMillisecondsSinceEpoch(base + seconds * 1000);
  }

  void _deadline(DateTime end) {
    _until = end;
    _expiry?.cancel();
    _expiry = Timer(end.difference(DateTime.now()), () {
      _interrupt('已超时');
      notifyListeners();
    });
  }

  void _begin(int epoch, String id, String pres, DateTime? end) {
    final key = '$_identity/$_lesson/$id';
    if (_problem == id || _claimed.contains(key) || pres.isEmpty) return;
    if (end != null && !end.isAfter(DateTime.now())) return;
    _interrupt('已切题');
    _problem = id;
    if (end != null) _deadline(end);
    final job = _job = CancelToken();
    final row = _entry = _log('正在解析题图');
    unawaited(_answer(epoch, id, key, pres, job, row));
  }

  Future<void> _answer(
    int epoch,
    String id,
    String key,
    String pres,
    CancelToken job,
    AnswerEntry row,
  ) async {
    bool valid() =>
        _valid(epoch) &&
        source.enabled &&
        !job.isCancelled &&
        _job == job &&
        _problem == id &&
        (_until == null || DateTime.now().isBefore(_until!));
    void update(String text) {
      row.message = text;
      notifyListeners();
    }

    try {
      final leader = source.primary!;
      final lesson = _lesson;
      final slide = await source.question(leader, pres, id);
      if (!valid()) return;
      final problem = slide.problem;
      if (problem == null ||
          problem.problemId != id ||
          ![1, 2].contains(problem.problemType)) {
        update('未提交 · 不支持此题型');
        return;
      }
      if (problem.answers.isNotEmpty) {
        update('已作答，跳过本题');
        return;
      }
      final decision = await source.solve(slide, job);
      if (!valid()) return;
      final result = '答案 ${decision.answers.join()}';
      if (!decision.canFill) {
        update('识别不确定，未提交');
        return;
      }
      if (!source.submit) {
        update('$result · 自动提交已关闭');
        return;
      }
      if (!_claimed.add(key)) return;
      final users = source.accounts;
      final order = [leader, ...users.where((u) => u.uid != leader.uid)];
      row.accounts.addAll(order.map(AccountReceipt.new));
      update(result);
      for (final receipt in row.accounts) {
        if (receipt != row.accounts.first) {
          await Future.any([
            Future<void>.delayed(gap),
            job.whenCancel.then<void>((_) {}),
          ]);
        }
        if (!valid() || !source.submit) break;
        final user = receipt.user;
        receipt.state = Receipt.sending;
        notifyListeners();
        LessonLink? link;
        try {
          if (!source.accounts.any((u) => u.uid == user.uid)) {
            throw const AssistantError('账号已移除');
          }
          if (user.uid != leader.uid) {
            await source.prepare(user, lesson);
            if (!valid() || !source.submit) break;
            final temp = _temporary = link = source.createLink();
            final ok = await source.connect(temp, user, lesson, (event) {
              if (event['op'] == 'lessonfinished' ||
                  event['message'] == 'lesson finished') {
                temp.close();
              }
            }, temp.close);
            if (!ok || !temp.ready) throw const AssistantError('连接失败');
          }
          if (!valid() || !source.submit) break;
          final ok = await source.send(user, lesson, problem, decision.answers);
          row.at = DateTime.now();
          receipt.state = ok ? Receipt.success : Receipt.failed;
          receipt.reason = ok ? '' : '提交未确认';
        } catch (e) {
          if (!valid()) break;
          receipt.state = Receipt.failed;
          receipt.reason = e is AssistantError ? e.message : '连接或提交失败';
        } finally {
          link?.close();
          if (_temporary == link) _temporary = null;
          notifyListeners();
        }
      }
    } catch (e) {
      if (valid()) {
        if (e is AssistantError) {
          update(e.message);
        } else if (e is DioException && e.response?.statusCode == 401) {
          update('DeepSeek 密钥无效');
        } else {
          update('题目读取或解析失败');
        }
      }
    } finally {
      for (final item in row.accounts) {
        if (item.state == Receipt.pending || item.state == Receipt.sending) {
          item.state = Receipt.skipped;
          item.reason = '未发送';
        }
      }
      if (_job == job) {
        _entry = null;
        _job = null;
      }
      notifyListeners();
    }
  }
}
