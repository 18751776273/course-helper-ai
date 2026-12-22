import 'dart:convert';
import 'dart:io';
import 'package:course_helper/assistant/answer_monitor.dart';
import 'package:course_helper/assistant/answer_source.dart';
import 'package:course_helper/assistant/deepseek.dart';
import 'package:course_helper/assistant/lesson_link.dart';
import 'package:course_helper/models/user.dart';
import 'package:course_helper/models/presentation.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class Classroom extends AnswerSource {
  late final HttpServer server;
  final linked = <String, WebSocket>{};
  final actions = <String>[];
  final times = <DateTime>[];
  int solves = 0;
  bool rejectB = false;
  @override
  bool get enabled => true;
  @override
  bool get submit => true;
  @override
  String get identity => 'demo/A';
  @override
  final accounts = [
    for (final id in ['A', 'B', 'C']) User.fromJson({'uid': id, 'name': id}),
  ];
  @override
  User get primary => accounts.first;
  @override
  Future<bool> configured() async => true;
  @override
  Future<List<String>> lessons() async => ['lesson1'];
  @override
  Future<void> prepare(User user, String lesson) async {}
  Future<void> listen() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.transform(WebSocketTransformer()).listen((ws) {
      String uid = '';
      ws.listen(
        (s) {
          final hello = jsonDecode(s);
          uid = hello['userid'];
          expect(hello['op'], 'hello');
          expect(hello['auth'], 'auth-$uid');
          expect(hello['lessonid'], 'lesson1');
          actions.add('open $uid');
          linked[uid] = ws;
          ws.add(
            jsonEncode({
              'op': 'hello',
              'presentation': 'deck1',
              'code': uid == 'B' && rejectB ? 403 : 0,
            }),
          );
        },
        onDone: () {
          actions.add('close $uid');
          linked.remove(uid);
        },
      );
    });
  }

  void unlock(String id, {int seconds = 40}) {
    linked['A']!.add(
      jsonEncode({
        'op': 'unlockproblem',
        'problem': {
          'prob': id,
          'limit': seconds,
          'dt': DateTime.now().millisecondsSinceEpoch,
        },
      }),
    );
  }

  @override
  Future<bool> connect(
    LessonLink link,
    User user,
    String lesson,
    void Function(Map<String, dynamic>) event,
    void Function() lost,
  ) => link.open(
    url: 'ws://127.0.0.1:${server.port}',
    user: user.uid,
    token: 'auth-${user.uid}',
    lesson: lesson,
    event: event,
    disconnected: lost,
  );
  @override
  Future<PresentationSlide> question(
    User user,
    String presentation,
    String id,
  ) async {
    expect(user.uid, 'A');
    expect(presentation, 'deck1');
    actions.add('question $id');
    return PresentationSlide.fromJson({
      'problem': {'problemId': id, 'problemType': 1},
    });
  }

  @override
  Future<Decision> solve(PresentationSlide slide, CancelToken cancel) async {
    solves++;
    actions.add('solve');
    return const Decision(['B'], .92, 'demo');
  }

  @override
  Future<bool> send(
    User user,
    String lesson,
    Problem problem,
    List<String> answers,
  ) async {
    actions.add('send ${user.uid}');
    times.add(DateTime.now());
    expect(linked.keys, contains(user.uid));
    expect(answers, ['B']);
    return user.uid != 'B';
  }
}

Future<void> until(bool Function() done) async {
  final timer = Stopwatch()..start();
  while (!done()) {
    if (timer.elapsed.inSeconds > 10) fail('local event timed out');
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void main() {
  late Classroom room;
  late AnswerMonitor monitor;
  setUp(() async {
    room = Classroom();
    await room.listen();
    monitor = AnswerMonitor(room, useService: false);
    await monitor.start();
  });
  tearDown(() async {
    monitor.stop();
    for (final ws in room.linked.values.toList()) {
      await ws.close();
    }
    await room.server.close(force: true);
  });
  test(
    'one persistent link, one solve, serial authenticated clients with a two second gap',
    () async {
      expect(room.actions, ['open A']);
      room.unlock('q1');
      room.unlock('q1');
      await until(() => room.actions.contains('close C'));
      expect(room.actions, [
        'open A',
        'question q1',
        'solve',
        'send A',
        'open B',
        'send B',
        'close B',
        'open C',
        'send C',
        'close C',
      ]);
      for (int i = 1; i < 3; i++) {
        expect(
          room.times[i].difference(room.times[i - 1]).inMilliseconds,
          greaterThanOrEqualTo(1950),
        );
      }
      expect(room.linked.keys, ['A']);
      expect(room.solves, 1);
      expect(monitor.entries.first.accounts.map((r) => r.state), [
        Receipt.success,
        Receipt.failed,
        Receipt.success,
      ]);
    },
  );
  test(
    'rapid drops back off even when hello succeeds, stop cancels retry',
    () async {
      await room.linked['A']!.close();
      await until(() => monitor.entries.first.message.contains('2 秒后重连'));
      await until(() => monitor.entries.first.message.startsWith('正在监听'));
      expect(room.actions.where((e) => e == 'open A'), hasLength(2));
      await room.linked['A']!.close();
      await until(() => monitor.entries.first.message.contains('4 秒后重连'));
      monitor.stop();
      await Future<void>.delayed(const Duration(milliseconds: 4200));
      expect(room.actions.where((e) => e == 'open A'), hasLength(2));
      expect(room.linked, isEmpty);
    },
  );
  test('stop during the gap cancels remaining accounts', () async {
    room.unlock('q1');
    await until(() => room.times.isNotEmpty);
    monitor.stop();
    await until(() => room.linked.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(room.times.length, 1);
    expect(monitor.entries[1].accounts.last.state, Receipt.skipped);
  });
  test('expiry stops queued sends', () async {
    room.unlock('q1', seconds: 1);
    await until(() => room.times.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(room.times.length, 1);
    expect(monitor.entries.first.accounts.last.reason, '已超时');
  });
  test(
    'a rejected handshake never sends and does not block later users',
    () async {
      room.rejectB = true;
      room.unlock('q1');
      await until(() => room.actions.contains('close C'));
      expect(room.actions, isNot(contains('send B')));
      expect(room.actions, contains('send C'));
      expect(monitor.entries.first.accounts[1].state, Receipt.failed);
    },
  );
}
