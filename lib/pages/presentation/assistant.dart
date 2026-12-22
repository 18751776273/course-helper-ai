part of 'presentation.dart';

mixin _AssistantMixin on _PresentationPageStateBase {
  final _solver = DeepSeek();
  final _run = QuestionRun();
  final _notes = <String, String>{};
  final _history = <String>[];
  Timer? _trigger;
  String? _liveId;
  DateTime? _deadline;
  String? get _runningId => _run.id;

  @override
  void _cancelAI() {
    _trigger?.cancel();
    if (_runningId != null && !_run.submitted(_runningId)) {
      _notes[_runningId!] = '已停止解析';
    }
    _run.cancel();
  }

  void _endQuestion() {
    _cancelAI();
    _liveId = null;
    _deadline = null;
  }

  bool get _withinTime =>
      _deadline == null || DateTime.now().isBefore(_deadline!);

  void _unlock(String id, int? seconds, int? dt) {
    if (id.isEmpty || _liveId == id) return;
    _endQuestion();
    _liveId = id;
    if (seconds != null && seconds > 0) {
      final started = dt != null && dt > 1000000000000
          ? DateTime.fromMillisecondsSinceEpoch(dt)
          : DateTime.now();
      _deadline = started.add(Duration(seconds: seconds));
    }
    _scheduleAI();
  }

  @override
  void _scheduleAI() {
    _trigger?.cancel();
    if (_runningId != null && _currentProblemId != _runningId) _cancelAI();
    final id = _liveId;
    if (id == null || !AssistantSettings.enabled || _run.handled(id)) return;
    _trigger = Timer(const Duration(milliseconds: 380), () {
      if (mounted &&
          id == _liveId &&
          id == _currentProblemId &&
          _currentSlideIndex == _currentLessonSlideIndex &&
          !_isLoading &&
          _withinTime &&
          _answer == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        _solve();
      }
    });
  }

  void _record(String id, String message) {
    if (!mounted) return;
    final time = TimeOfDay.now().format(context);
    setState(() {
      _notes[id] = message;
      _history.insert(0, '$time   $id\n$message');
      if (_history.length > 50) _history.removeLast();
    });
  }

  void _manual() {
    _cancelAI();
    _run.cancel(edited: _currentProblemId);
  }

  Future<void> _solve({bool manual = false}) async {
    final problem = _currentProblem;
    if (problem == null ||
        ![1, 2].contains(problem.problemType) ||
        _currentSlideIndex >= _slides.length ||
        _currentSlideIndex < 0 ||
        _isLoading ||
        _runningId != null) {
      return;
    }
    final id = problem.problemId;
    if (!_unlockedProblemIds.contains(id) || _run.submitted(id)) return;
    final job = _run.start(id, manual: manual);
    if (job == null) return;
    final slide = _slides[_currentSlideIndex];
    final previous = _answer?.join(',');
    final watch = Stopwatch()..start();
    bool current() =>
        mounted &&
        _run.current(job, _currentProblemId) &&
        !_isLoading &&
        _currentProblemId == id &&
        _currentSlideIndex >= 0 &&
        _currentSlideIndex < _slides.length &&
        identical(_slides[_currentSlideIndex], slide) &&
        !_run.submitted(id) &&
        (manual ||
            (AssistantSettings.enabled &&
                _liveId == id &&
                _withinTime &&
                _currentSlideIndex == _currentLessonSlideIndex));
    void status(String message) {
      if (current()) setState(() => _notes[id] = message);
    }

    try {
      status('正在准备题目…');
      final key = await AssistantSettings.read();
      if (!current()) return;
      final options = {
        for (final o in problem.options ?? <ProblemOption>[]) o.key: o.value,
      };
      if (options.length != problem.options?.length) {
        throw const AssistantError('题目选项缺失或重复');
      }
      final decision = await _solver.solve(
        images: [slide['coverAlt'] ?? '', slide['cover'] ?? ''],
        body: problem.body,
        options: options,
        type: problem.problemType,
        key: key,
        cancel: job,
        status: status,
        refresh: manual,
      );
      if (!current() || _answer?.join(',') != previous) return;
      final ms = watch.elapsedMilliseconds;
      final letters = decision.answers.join();
      final confidence = (decision.confidence * 100).round();
      final reason = decision.reason;
      final summary = '$letters · $confidence% · $ms ms\n$reason';
      if (!decision.canFill || previous != null || !_withinTime) {
        _record(id, '未改动选项 · $summary');
        return;
      }
      setState(() => _answer = decision.answers);
      _record(id, '已回填 $summary');
      if (!manual &&
          current() &&
          AssistantSettings.submit &&
          _answer?.join() == letters &&
          (_countdownSeconds == null || _countdownSeconds! > 0) &&
          _run.claimSubmission(id)) {
        // Snapshot once before dispatch. A later slide cannot change the answer in flight.
        final users = List.of(AccountManager.allAccounts);
        final result = await ApiService.sendForEachUser<Map<String, dynamic>>(
          users,
          (user) async {
            final api = RCCourseApi(user);
            if (!api.hasLesson(widget.lessonId)) return null;
            return api.answer(
              id,
              problem.problemType,
              options: List.of(decision.answers),
            );
          },
        );
        final failed = <String>[];
        for (int i = 0; i < result.length; i++) {
          if (result[i]?['code'] != 0) failed.add(users[i].name);
        }
        final total = users.length;
        final ok = total - failed.length;
        final detail = failed.isEmpty ? '' : '\n未确认 ${failed.join('、')}';
        _record(id, '提交成功 $ok/$total · $summary$detail');
      }
    } on AssistantError catch (e) {
      if (current()) _record(id, e.message);
    } on DioException catch (e) {
      if (current()) {
        final code = e.response?.statusCode;
        _record(id, switch (code) {
          401 => '密钥无效，请检查 DeepSeek 设置',
          402 => 'DeepSeek 余额不足',
          429 => '请求过于频繁，请稍后重试',
          null => '请求超时或网络连接失败',
          _ => '请求失败 HTTP $code',
        });
      }
    } catch (_) {
      if (current()) _record(id, '解析失败，请检查题目和密钥');
    } finally {
      if (mounted && _run.finish(job)) {
        setState(() {
          if (!_withinTime && !_run.submitted(id)) _notes[id] = '答题时间已结束';
        });
      }
    }
  }

  Widget _assistantPanel() {
    final id = _currentProblemId;
    if (id == null ||
        !_unlockedProblemIds.contains(id) ||
        ![1, 2].contains(_currentProblem?.problemType)) {
      return const SizedBox.shrink();
    }
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AssistantSettings.enabled
                        ? 'DeepSeek · 自动解析'
                        : 'DeepSeek Flash',
                  ),
                ),
                if (!_run.submitted(id))
                  TextButton(
                    onPressed: () {
                      if (_runningId != null) {
                        setState(_manual);
                      } else {
                        _solve(manual: true);
                      }
                    },
                    child: Text(_runningId != null ? '停止' : '手动解析'),
                  ),
              ],
            ),
            if (_notes[id] != null) SelectableText(_notes[id]!),
          ],
        ),
      ),
    );
  }

  List<Widget> _aiActions() => [
    IconButton(
      tooltip: '本次课堂解析记录',
      icon: const Icon(Icons.history),
      onPressed: () {
        showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: _history.isEmpty
                ? const ListTile(title: Text('本次课堂暂无解析记录'))
                : ListView(
                    children: [
                      for (final entry in _history)
                        ListTile(title: SelectableText(entry)),
                    ],
                  ),
          ),
        );
      },
    ),
    IconButton(
      tooltip: '雨课堂 AI 助手',
      icon: const Icon(Icons.auto_awesome_outlined),
      onPressed: () async {
        setState(_cancelAI);
        await AssistantSettings.open(context);
        if (mounted) {
          setState(() {});
          _scheduleAI();
        }
      },
    ),
  ];
}
