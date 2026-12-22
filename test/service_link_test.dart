import 'dart:isolate';
import 'package:course_helper/assistant/service_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'monitor_test.dart' show Classroom, until;

void _worker(SendPort main) {
  final host = LessonSocketHost();
  final control = ReceivePort();
  main.send([host.port, control.sendPort]);
  control.listen((_) {
    host.dispose();
    control.close();
  });
}

void main() {
  late Classroom room;
  late SendPort port;
  late SendPort shutdown;
  late Isolate worker;
  setUp(() async {
    room = Classroom();
    await room.listen();
    final ready = ReceivePort();
    worker = await Isolate.spawn(_worker, ready.sendPort);
    final channels = await ready.first as List;
    port = channels.first as SendPort;
    shutdown = channels.last as SendPort;
    ready.close();
  });
  tearDown(() async {
    worker.kill(priority: Isolate.immediate);
    for (final ws in room.linked.values.toList()) {
      await ws.close();
    }
    await room.server.close(force: true);
  });

  test(
    'service delivers hello and events, then reports service shutdown once',
    () async {
      final link = ServiceLessonLink(port);
      final events = <String>[];
      var losses = 0;
      expect(
        await room.connect(
          link,
          room.primary,
          'lesson1',
          (data) => events.add(data['op']),
          () => losses++,
        ),
        isTrue,
      );
      room.unlock('q1');
      await until(() => events.length == 2);
      expect(events, ['hello', 'unlockproblem']);
      expect(link.ready, isTrue);
      shutdown.send('stop');
      await until(() => losses == 1);
      expect(link.ready, isFalse);
      link.close();
      expect(losses, 1);
    },
  );

  test('rejected handshake never reports a connected socket', () async {
    room.rejectB = true;
    final link = ServiceLessonLink(port);
    expect(
      await room.connect(
        link,
        room.accounts[1],
        'lesson1',
        (_) => fail('rejected event'),
        () => fail('never connected'),
      ),
      isFalse,
    );
    expect(link.ready, isFalse);
  });

  test(
    'late close of previous listener cannot cancel its replacement',
    () async {
      final first = ServiceLessonLink(port);
      final next = ServiceLessonLink(port);
      var losses = 0;
      expect(
        await room.connect(
          first,
          room.primary,
          'lesson1',
          (_) {},
          () => losses++,
        ),
        isTrue,
      );
      expect(
        await room.connect(
          next,
          room.accounts[1],
          'lesson1',
          (_) {},
          () => fail('replacement disconnected'),
        ),
        isTrue,
      );
      await until(() => losses == 1);
      first.close();
      await until(() => !room.linked.containsKey('A'));
      expect(next.ready, isTrue);
      next.close();
      await until(() => room.linked.isEmpty);
    },
  );
}
