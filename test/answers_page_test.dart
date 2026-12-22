import 'package:course_helper/assistant/answer_monitor.dart';
import 'package:course_helper/assistant/answer_source.dart';
import 'package:course_helper/models/user.dart';
import 'package:course_helper/pages/answers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Waiting extends AnswerSource {
  @override
  bool get enabled => true;
  @override
  String get identity => 'test';
  @override
  User get primary => User.fromJson({'uid': 'a', 'name': 'A'});
  @override
  Future<bool> configured() async => true;
  @override
  Future<List<String>> lessons() async => [];
}

void main() {
  testWidgets(
    'one button toggles listening, then shows timed per-account receipts',
    (tester) async {
      final monitor = AnswerMonitor(Waiting(), useService: false);
      await tester.pumpWidget(MaterialApp(home: AnswersPage(monitor: monitor)));
      expect(find.bySubtype<ButtonStyleButton>(), findsOneWidget);
      await tester.tap(find.text('开始监听'));
      await tester.pumpAndSettle();
      expect(find.text('正在等待开课'), findsOneWidget);
      await tester.tap(find.text('停止监听'));
      await tester.pumpAndSettle();
      expect(find.text('开始监听'), findsOneWidget);
      expect(monitor.running, isFalse);
      final entry = AnswerEntry('答案 B')..at = DateTime(2026, 12, 17, 9, 5);
      for (final id in ['A', 'B', 'C']) {
        entry.accounts.add(
          AccountReceipt(User.fromJson({'name': id, 'uid': id}))
            ..state = id == 'C' ? Receipt.failed : Receipt.success,
        );
      }
      monitor.entries.insert(0, entry);
      await tester.pumpWidget(MaterialApp(home: AnswersPage(monitor: monitor)));
      await tester.pumpAndSettle();
      expect(find.text('09:05'), findsOneWidget);
      for (final label in ['A √', 'B √', 'C ×']) {
        expect(find.text(label, findRichText: true), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
