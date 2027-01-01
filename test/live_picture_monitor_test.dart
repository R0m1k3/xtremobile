import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_output_guard.dart';
import 'package:xtremobile/features/iptv/services/live_picture_monitor.dart';

void main() {
  late LiveOutputGuard guard;
  late LivePictureMonitor monitor;
  late Map<String, String> properties;
  late List<PictureAction> actions;
  late bool ready, hasVideo;
  Completer<String>? pending;
  int reads = 0;

  setUp(() {
    ready = hasVideo = true;
    pending = null;
    reads = 0;
    properties = {
      'current-tracks/video/id': '1',
      'vo-configured': 'no',
      'demuxer-cache-duration': '4.3',
    };
    actions = [];
    guard = LiveOutputGuard()..start('first');
    monitor = LivePictureMonitor(
      guard: guard,
      read: (key) async {
        reads++;
        return pending == null ? properties[key]! : await pending!.future;
      },
      ready: () => ready,
      hasVideo: () => hasVideo,
      onFailure: actions.add,
    );
  });

  const tick = Duration(seconds: 1);

  testWidgets('a configured picture slows the checks, a loss retries once',
      (tester) async {
    properties['vo-configured'] = 'yes';
    monitor.watch();
    await tester.pump(tick);
    final afterPicture = reads;
    expect(afterPicture, greaterThan(0));
    await tester.pump(const Duration(seconds: 9));
    expect(reads, afterPicture);

    properties['current-tracks/video/id'] = '';
    await tester.pump(tick);
    expect(actions, isEmpty);
    await tester.pump(tick);
    expect(actions, [PictureAction.reopen]);
    guard.start('first');
    monitor.watch();
    await tester.pump(tick);
    await tester.pump(tick);
    expect(actions, [PictureAction.reopen, PictureAction.software]);
    monitor.watch();
    await tester.pump(const Duration(seconds: 20));
    expect(actions, hasLength(2));
  });

  testWidgets('never blames a missing surface, radio or slow network',
      (tester) async {
    monitor.watch();
    for (var i = 0; i < 12; i++) {
      ready = i >= 4;
      hasVideo = i < 4 || i >= 8;
      if (i >= 8) properties['demuxer-cache-duration'] = '0.2';
      await tester.pump(tick);
    }
    expect(actions, isEmpty);
    properties['demuxer-cache-duration'] = '4';
    for (var i = 0; i < 3; i++) {
      await tester.pump(tick);
    }
    expect(actions, [PictureAction.software]);
  });

  testWidgets('a late answer after zapping cannot restart the next stream',
      (tester) async {
    monitor.watch();
    await tester.pump(tick);
    await tester.pump(tick);
    pending = Completer<String>();
    await tester.pump(tick);
    monitor.cancel();
    guard.start('second');
    pending!.complete('');
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(actions, isEmpty);
    expect(guard.output, LiveOutput.direct);
  });
}
