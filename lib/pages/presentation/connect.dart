part of 'presentation.dart';

mixin _ConnectMixin on _PresentationPageStateBase, _AssistantMixin {
  Future<void> _connectWebSocket() async {
    try {
      late String lessonUrl;
      final currentServerName = PlatformManager().currentServer.name;
      lessonUrl = currentServerName == 'yuketang'?
      'wss://www.yuketang.cn/wsapp/' : 'wss://$currentServerName.yuketang.cn/wsapp/';

      final ws = await WebSocket.connect(lessonUrl);
      if (!mounted) { await ws.close(); return; }
      _ws = ws;

      final helloData = {
        "op": "hello",
        "userid": AccountManager.currentSessionId,
        "role": "student",
        "auth": RCCourseApi().lessonToken,
        "lessonid": widget.lessonId
      };

      ws.add(jsonEncode(helloData));

      ws.listen(
        (message) {
          if (mounted) _handleMessage(message);
        },
        onDone: () { if (mounted) setState(_endQuestion); },
        onError: (Object error) { if (mounted) setState(_endQuestion); },
      );
    } catch (e) {
      logger.e('WebSocket 连接失败：$e');
    }
  }

  void _handleMessage(dynamic message) async {
    try {
      final data = jsonDecode(message);
      final op = data['op'];

      logger.d('WebSocket S2C：$message');

      final messageText = data['message'];

      switch (op) {
        case 'hello':
          if (messageText == 'lesson finished') {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('课堂已结束')),
                );
              }
            });
            return;
          }

          final presentationId = data['presentation'];
          final slideIndex = data['slideindex'];
          final timeline = data['timeline'] as List?;

          String? latestPresId;
          int? latestSlideIndex;
          if (timeline != null) {
            for (var event in timeline.reversed) {
              if (event['type'] == 'slide' && event['pres'] != null) {
                latestPresId = event['pres'];
                latestSlideIndex = event['si'];
                break;
              }
            }
          }

          final targetPresId = latestPresId ?? presentationId;
          final targetSlideIndex = latestSlideIndex ?? slideIndex;

          if (targetPresId != null) {
            await _loadPresentation(targetPresId);
            if (targetSlideIndex != null && targetSlideIndex > 0) {
              _toSlide(targetSlideIndex, animate: false);
            }
          }

          if (timeline != null) {
            _addTimelineEvents(timeline);
            final event=timeline.reversed.where((e)=>e['type']=='problem').firstOrNull;
            if (event!=null && event['prob']!=null && event['dt'] is int && event['limit'] is int && event['limit']>0) {
              final id=event['prob'].toString();
              final left=event['dt']+event['limit']*1000-DateTime.now().millisecondsSinceEpoch;
              if (left>0 && left<=event['limit']*1000 && id==_currentProblemId && _liveId==null) {
                _countdownSeconds=(left/1000).ceil();
                _startCountdown(_countdownSeconds!);
                _unlock(id,event['limit'],event['dt']);
              }
            }
          }

          setState(() {
            _isInitialized = true;
          });
          break;

        case 'unlockproblem':
          final problemData = data['problem'];
          if (problemData != null) {
            // WebSocket 消息中使用 'prob' 或 'sid' 作为题目ID
            final problemId = (problemData['prob'] ?? problemData['sid'])?.toString();
            final limit = int.tryParse(problemData['limit'].toString());
            final dt = int.tryParse(problemData['dt'].toString());
            if (problemId == null || problemId.isEmpty || problemId == _liveId) break;
            _countdownTimer?.cancel();
            setState(() {
              _countdownSeconds = limit != null && limit > 0 ? limit : null;
              if (!_unlockedProblemIds.contains(problemId)) _unlockedProblemIds.add(problemId);
              if (_currentProblemId == problemId && dt != null) {
                _currentProblem = _currentProblem!.copyWith(dt: dt);
              }
            });
            if (limit != null && limit > 0) _startCountdown(limit);
            _unlock(problemId, limit, dt);
          }
          break;

        case 'showpresentation':
          final presentationId = data['presentation'];
          final slideIndex = data['slideindex'];
          final timeline = data['timeline'] as List?;
          // final shownow = data['shownow'] ?? false;

          if (presentationId != null && presentationId != _currentPresentationId) {
            await _loadPresentation(presentationId);
          }

          if (slideIndex != null) {
            _toSlide(slideIndex);
          }

          if (timeline != null) {
            _addTimelineEvents(timeline);
          }
          break;

        case 'slide':
        case 'slidenav':
          final slideIndex = op == 'slide' ?
          data['slideindex'] : data['slide']?['si'];
          if (slideIndex != null) {
            _toSlide(slideIndex);
          }
          break;

        case 'extendtime':
          // 延时
          final problemData = data['problem'];
          if (problemData != null) {
            final extend = problemData['extend'];
            if (extend != null && extend > 0) {
              if (_deadline != null) _deadline = _deadline!.add(Duration(seconds: extend.toInt()));
              setState(() {
                if (_countdownSeconds != null) {
                  _countdownSeconds = (_countdownSeconds! + extend).toInt();
                }
              });
            }
          }
          break;

        case 'callpaused':
          // 随机点名
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final dt = eventData['dt'];
            if (code == 'RANDOM_PICK') {
              setState(() {
                _timeline.add(TimelineEvent(
                  type: 'randompick',
                  code: 'RANDOM_PICK',
                  title: eventData['title'],
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt)
                ));
              });
              _notifyRandomPick(data);
            }
          }
          break;

        case 'lockproblem':
        case 'finishproblem':
          _endQuestion();
          break;
        case 'showfinished':
          _endQuestion();
          // 幻灯片结束放映
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final title = eventData['title'];
            final dt = eventData['dt'];

            if (code == 'SHOW_FINISH') {
              setState(() {
                _timeline.add(TimelineEvent(
                  type: 'event',
                  code: code,
                  title: title,
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt),
                ));
              });
            }
          }
          break;

        case 'lessonfinished':
          _endQuestion();
          // 下课
          final eventData = data['event'];
          if (eventData != null) {
            final code = eventData['code'];
            final title = eventData['title'];
            final dt = eventData['dt'];

            if (code == 'LESSON_FINISH') {
              setState(() {
                _timeline.add(TimelineEvent(
                  type: 'event',
                  code: code,
                  title: title,
                  timestamp: DateTime.fromMillisecondsSinceEpoch(dt)
                ));
              });
            }
          }
          break;
        case 'notification':
          for (final notification in data['notifications']) {
            _handleNotification(notification['content'], notification['code']);
          }
      }
    } catch (e) {
      logger.e('解析消息失败：$e');
    }
  }

  void _notifyRandomPick(dynamic data) {
    final uid = data['uid'].toString();
    if (!AccountManager.allAccounts.any((u) => u.uid == uid)) {
      return;
    }

    NotificationService().show(
      title: '随机点名',
      body: '你被选中了：${data['name']}',
      androidDetails: const AndroidNotificationDetails(
        'random_pick_channel',
        '随机点名',
        channelDescription: '雨课堂随机点名通知'
      )
    );
  }

  Future<void> _handleNotification(String content, String code) async {
    final event = TimelineEvent(
        type: 'notification',
        code: code,
        title: content,
        timestamp: DateTime.now()
    );
    setState(() {
      _timeline.add(event);
    });
    _scrollTimelineToBottom();

    if (code != 'location_checkin_need_sign') return;

    // 查询所有账号签到状态
    final allAccounts = AccountManager.allAccounts;
    final getResults = await ApiService.sendForEachUser(
      allAccounts,
          (user) async {
        final api = RCCourseApi(user);
        return await api.getCheckIn();
      },
    );

    int signedCount = 0;

    for (int i = 0; i < getResults.length; i++) {
      final result = getResults[i];
      final user = allAccounts[i];

      if (result == null) continue;
      if (!result['needLocationSignIn']) {
        signedCount++;
        continue;
      }

      // 使用返回的位置信息自动签到
      final Map<String, dynamic> session = result['session'];

      final api = RCCourseApi(user);
      final submitResult = await api.submitLocationCheckIn(
          widget.lessonId, session['centerLat'], session['centerLng'], session['locationName']
      );

      if (submitResult != null && submitResult['code'] == 0) {
        signedCount++;
      }
    }

    // 更新时间线签到状态
    final total = allAccounts.length;
    String subtitle;
    if (total == 0) {
      subtitle = '无账号';
    } else if (signedCount >= total) {
      subtitle = '已签到 ($signedCount/$total)';
    } else if (signedCount > 0) {
      subtitle = '部分已签到 $signedCount/$total';
    } else {
      subtitle = '未签到';
    }
    if (mounted) {
      setState(() {
        event.subtitle = subtitle;
      });
    }
  }
}

