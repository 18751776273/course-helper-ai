import 'dart:async';
import 'package:dio/dio.dart';
import '../api/course.dart';
import '../models/presentation.dart';
import '../models/user.dart';
import '../platform.dart';
import '../session/account.dart';
import 'deepseek.dart';
import 'lesson_link.dart';
import 'settings.dart';

/// The monitor uses the same account, classroom and HTTP answer APIs as the
/// normal presentation page, without creating a presentation widget.
class AnswerSource {
  final _solver = DeepSeek();
  String get identity => [
    PlatformManager().currentPlatform.name,
    PlatformManager().currentServer.name,
    AccountManager.currentSessionId,
  ].join('/');
  User? get primary =>
      PlatformManager().isRainClassroom ? AccountManager.currentUser : null;
  List<User> get accounts => List.of(AccountManager.allAccounts);
  bool get enabled => AssistantSettings.enabled;
  bool get submit => AssistantSettings.submit;
  Future<bool> configured() async =>
      (await AssistantSettings.read()).isNotEmpty;

  Future<List<String>> lessons() async {
    final rows = await RCCourseApi.getOnLesson();
    if (rows == null) throw const AssistantError('查询课堂失败，请检查登录状态');
    final ids = rows
        .map((x) => x['lessonId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (ids.length > 1 && AssistantSettings.schedule.isNotEmpty) {
      final courses = await RCCourseApi.getCoursesList(rows);
      final now = DateTime.now();
      final matched = courses
          ?.where(
            (c) => AssistantSettings.schedule.any((w) => w.matches(c, now)),
          )
          .toList();
      if (matched?.length == 1) return [matched!.single.lessonId!];
    }
    return ids.toList();
  }

  Future<void> prepare(User user, String lesson) async {
    final api = RCCourseApi(user);
    if (api.hasLesson(lesson)) return;
    final code = await api.checkIn(lesson);
    if (code == 50070) throw const AssistantError('需先扫码签到');
    if (code != 0 || !api.hasLesson(lesson)) {
      throw const AssistantError('未能进入课堂');
    }
  }

  LessonLink createLink() => LessonLink();
  Future<bool> connect(
    LessonLink link,
    User user,
    String lesson,
    void Function(Map<String, dynamic>) event,
    void Function() lost,
  ) {
    final server = PlatformManager().currentServer.name;
    final host = server == 'yuketang' ? 'www' : server;
    final api = RCCourseApi(user);
    if (!api.hasLesson(lesson)) return Future.value(false);
    return link.open(
      url: 'wss://$host.yuketang.cn/wsapp/',
      user: user.uid,
      token: api.lessonToken ?? '',
      lesson: lesson,
      event: event,
      disconnected: lost,
    );
  }

  Future<PresentationSlide> question(
    User user,
    String presentation,
    String id,
  ) async {
    final data = await RCCourseApi(user).getPresentation(presentation);
    final slides = data?['slides'] as List?;
    final row = slides
        ?.where((item) => item['problem']?['problemId']?.toString() == id)
        .firstOrNull;
    if (row == null) throw const AssistantError('未找到当前题目');
    return PresentationSlide.fromJson(row);
  }

  Future<Decision> solve(PresentationSlide slide, CancelToken cancel) async {
    final p = slide.problem!;
    final options = {
      for (final o in p.options ?? <ProblemOption>[]) o.key: o.value,
    };
    if (options.length != p.options?.length) {
      throw const AssistantError('题目选项不完整');
    }
    final key = await AssistantSettings.read();
    if (cancel.isCancelled) throw const AssistantError('已停止');
    return _solver.solve(
      images: [slide.coverAlt, slide.cover],
      body: p.body,
      options: options,
      type: p.problemType,
      key: key,
      cancel: cancel,
      status: (_) {},
    );
  }

  Future<bool> send(
    User user,
    String lesson,
    Problem problem,
    List<String> answers,
  ) async {
    final api = RCCourseApi(user);
    if (!api.hasLesson(lesson)) return false;
    final result = await api.answer(
      problem.problemId,
      problem.problemType,
      options: List.of(answers),
    );
    return result?['code'] == 0;
  }
}
