import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/av_sync_guard.dart';

void main() {
  test('a short gap or no measure does nothing', () {
    final guard = AvSyncGuard();
    expect(guard.sample(null), AvSyncAction.none);
    expect(guard.sample(0.05), AvSyncAction.none);
    expect(guard.sample(-2.0), AvSyncAction.none); // once: a zap, a hiccup
    expect(guard.sample(0.1), AvSyncAction.none);
    expect(guard.sample(2.0), AvSyncAction.none); // counted from one again
    expect(guard.dropping, isFalse);
  });

  test('a gap that lasts drops frames, then reloads once', () {
    final guard = AvSyncGuard();
    expect(guard.sample(0.8), AvSyncAction.none);
    expect(guard.sample(-0.9), AvSyncAction.dropLateFrames);
    expect(guard.dropping, isTrue);

    // Late but not severe: dropping frames is enough, no reload.
    expect(guard.sample(0.6), AvSyncAction.none);
    expect(guard.sample(0.6), AvSyncAction.none);
    expect(guard.sample(0.6), AvSyncAction.none);
    expect(guard.sample(0.6), AvSyncAction.none);

    expect(guard.sample(1.5), AvSyncAction.none);
    expect(guard.sample(1.5), AvSyncAction.none);
    expect(guard.sample(1.5), AvSyncAction.reload);

    // Never a second reload on the same channel.
    for (var i = 0; i < 10; i++) {
      expect(guard.sample(3.0), AvSyncAction.none);
    }
  });

  test('back in sync: every frame is shown again', () {
    final guard = AvSyncGuard();
    guard.sample(1.0);
    expect(guard.sample(1.0), AvSyncAction.dropLateFrames);
    expect(guard.sample(0.05), AvSyncAction.showAllFrames);
    expect(guard.dropping, isFalse);
    expect(guard.sample(0.05), AvSyncAction.none);
  });

  test('a gap that comes back keeps dropping, no back and forth', () {
    final guard = AvSyncGuard();
    guard.sample(1.0);
    guard.sample(1.0);
    expect(guard.sample(0.05), AvSyncAction.showAllFrames);
    guard.sample(1.0);
    expect(guard.sample(1.0), AvSyncAction.dropLateFrames);
    expect(guard.sample(0.05), AvSyncAction.none);
    expect(guard.dropping, isTrue);
  });

  test('back in sync, then another channel: everything starts again', () {
    final guard = AvSyncGuard();
    guard.sample(1.0);
    expect(guard.sample(1.0), AvSyncAction.dropLateFrames);
    expect(guard.sample(0.0), AvSyncAction.showAllFrames);
    guard.reset();
    expect(guard.dropping, isFalse);
    expect(guard.sample(1.0), AvSyncAction.none);
    expect(guard.sample(1.0), AvSyncAction.dropLateFrames);
  });
}
