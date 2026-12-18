import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/utils/serial_queue.dart';

void main() {
  test('jobs never overlap and keep their order, even after a failure',
      () async {
    final queue = SerialQueue();
    final log = <String>[];
    var running = 0;
    var most = 0;

    Future<String> job(String name, {bool fails = false}) async {
      running++;
      if (running > most) most = running;
      log.add('start $name');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      running--;
      log.add('end $name');
      if (fails) throw StateError(name);
      return name;
    }

    final a = queue.add(() => job('a'));
    final b = queue.add(() => job('b', fails: true));
    final c = queue.add(() => job('c'));

    expect(await a, 'a');
    await expectLater(b, throwsStateError);
    expect(await c, 'c');
    expect(most, 1);
    expect(log,
        ['start a', 'end a', 'start b', 'end b', 'start c', 'end c']);
  });
}
