import 'dart:convert';
import 'package:course_helper/api/api_service.dart';
import 'package:course_helper/models/user.dart';
import 'package:course_helper/assistant/question_run.dart';
import 'package:course_helper/assistant/deepseek.dart';
import 'package:course_helper/assistant/schedule.dart';
import 'package:course_helper/assistant/settings.dart';
import 'package:course_helper/models/course.dart';
import 'package:course_helper/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('multi-account dispatch visits every account and preserves result order', () async {
    final users = [
      for (final id in ['one', 'two', 'three'])
        User.fromJson({'uid': id, 'platform': 'rainClassroom'}),
    ];
    final seen = <String>[];
    final result = await ApiService.sendForEachUser<int>(users, (user) async {
      seen.add(user.uid);
      if (user.uid == 'two') return null;
      if (user.uid == 'one') {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return user.uid == 'one' ? 0 : 1;
    });
    expect(seen, ['one', 'two', 'three']);
    expect(result, [0, null, 1]);
  });
  test(
    'manual edits cancel stale responses and guard against duplicate unlocks',
    () {
      final run = QuestionRun();
      final first = run.start('1', manual: false)!;
      expect(run.current(first, '1'), isTrue);
      expect(run.current(first, '2'), isFalse);
      run.cancel(edited: '1');
      expect(first.isCancelled, isTrue);
      expect(run.start('1', manual: false), isNull);
      final next = run.start('2', manual: false)!;
      expect(run.finish(first), isFalse);
      expect(run.current(next, '2'), isTrue);
      expect(run.claimSubmission('2'), isTrue);
      expect(run.claimSubmission('2'), isFalse);
      expect(run.finish(next), isTrue);
      expect(run.start('2', manual: true), isNull);
      expect(run.start('1', manual: true), isNotNull);
    },
  );
  const labels = ['A', 'B'];
  String response(
    List<String> picks, {
    double confidence = .75,
    String type = 'single',
  }) => jsonEncode({
    'question': '1+1=?',
    'options': {'A': '2', 'B': '3'},
    'answers': picks,
    'confidence': confidence,
    'question_type': type,
    'reason': '计算',
  });
  test('strict single and multiple answer validation', () {
    expect(Decision.parse(response(['A']), labels, 1).canFill, isTrue);
    expect(
      Decision.parse(response([], confidence: 0), labels, 1).canFill,
      isFalse,
    );
    expect(
      Decision.parse(response(['A'], confidence: .74), labels, 1).canFill,
      isFalse,
    );
    expect(
      Decision.parse(response(['B', 'A'], type: 'multiple'), labels, 2).answers,
      labels,
    );
    for (final picks in [
      ['A', 'B'],
      ['A', 'A'],
      ['C'],
    ]) {
      expect(
        () => Decision.parse(response(picks), labels, 1),
        throwsA(isA<AssistantError>()),
      );
    }
    expect(
      () => Decision.parse(response(['B']), labels, 2),
      throwsA(isA<AssistantError>()),
    );
    expect(
      () => Decision.parse(response(['B']), [...labels, 'C'], 1),
      throwsA(isA<AssistantError>()),
    );
  });
  test('restrict image origins', () {
    expect(DeepSeek.allowed('https://yangtse-pri-ups.yuketang.cn/foo'), isTrue);
    for (final url in [
      'https://yuketang.cn.invalid/photo',
      'http://a.yuketang.cn',
      'https://user@a.yuketang.cn',
      'https://a.yuketang.cn:8080',
    ]) {
      expect(DeepSeek.allowed(url), isFalse);
    }
  });
  test(
    'download image without auth, send base64 only to official API, reuse SHA-256 cache',
    () async {
      final solver = DeepSeek();
      var posts = 0;
      solver.http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            expect(req.followRedirects, isFalse);
            expect(req.headers.containsKey('Cookie'), isFalse);
            if (req.method == 'GET') {
              expect(req.headers.containsKey('Authorization'), isFalse);
              return handler.resolve(
                Response<ResponseBody>(
                  requestOptions: req,
                  headers: Headers.fromMap({
                    'content-type': ['image/png'],
                  }),
                  data: ResponseBody.fromBytes(
                    [1, 2, 3],
                    200,
                    headers: {
                      'content-type': ['image/png'],
                    },
                  ),
                ),
              );
            }
            posts++;
            expect(
              req.uri.toString(),
              'https://api.deepseek.com/chat/completions',
            );
            expect(req.headers['Authorization'], 'Bearer mock');
            expect(req.data['model'], 'deepseek-flash');
            expect(
              req.data['messages'][1]['content'][1]['image_url']['url'],
              'data:image/png;base64,AQID',
            );
            handler.resolve(
              Response(
                requestOptions: req,
                data: <String, dynamic>{
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {
                        'content': response(['A']),
                      },
                    },
                  ],
                },
              ),
            );
          },
        ),
      );
      for (int i = 0; i < 2; i++) {
        final decision = await solver.solve(
          images: ['https://a.yuketang.cn/foo'],
          body: '',
          options: {'A': '', 'B': ''},
          type: 1,
          key: 'mock',
          cancel: CancelToken(),
          status: (_) {},
        );
        expect(decision.answers, ['A']);
      }
      expect(posts, 1);
    },
  );
  test(
    'schedule matches only active names, respects both margins and merged lesson cells',
    () {
      final csv = [
        '1',
        '09.07-09.13',
        '内科',
        '~',
        ...List.filled(48, ''),
      ].join(',');
      final window = parseSchedule(csv, defaultTerm, defaultAliases).single;
      final course = Course.fromRCJson({
        'course_name': '内科学（1）',
        'lesson_id': '42',
      });
      expect(window.matches(course, DateTime(2026, 9, 7, 8, 9)), isFalse);
      expect(window.matches(course, DateTime(2026, 9, 7, 8, 10)), isTrue);
      expect(window.matches(course, DateTime(2026, 9, 7, 9, 20)), isTrue);
      expect(window.matches(course, DateTime(2026, 9, 7, 9, 21)), isFalse);
      expect(
        () => parseSchedule('$csv,', defaultTerm, defaultAliases),
        throwsFormatException,
      );
    },
  );
  testWidgets('settings save API key via platform channel only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await StorageManager.initialize();
    String? stored;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      AssistantSettings.channel,
      (MethodCall call) async {
        if (call.method == 'write') stored = call.arguments;
        return null;
      },
    );
    await tester.pumpWidget(const MaterialApp(home: AssistantSettings()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'mock-value');
    await tester.tap(find.text('自动解析并回填'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
    expect(stored, 'mock-value');
    expect(AssistantSettings.enabled, isTrue);
    expect(AssistantSettings.submit, isTrue);
    expect(
      StorageManager.prefs.getKeys().any(
        (k) => StorageManager.prefs.get(k) == 'mock-value',
      ),
      isFalse,
    );
  });
}
