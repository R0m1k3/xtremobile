import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_output_guard.dart';

void main() {
  late LiveOutputGuard guard;
  setUp(() => guard = LiveOutputGuard());

  /// One look at the player: by default a stream that arrives well (5 s
  /// loaded) with a picture to show.
  PictureAction look({
    bool picture = false,
    bool hasVideo = true,
    bool dropped = false,
    double buffered = 5,
  }) =>
      guard.sample(
        hasVideo: hasVideo,
        picture: picture,
        dropped: dropped,
        buffered: buffered,
      );

  /// [channel] never shows anything on the chip.
  void fail(String channel) {
    guard.start(channel);
    expect(look(dropped: true), PictureAction.none);
    expect(look(dropped: true), PictureAction.software);
  }

  test('the chip first, and it stays there when the picture comes', () {
    guard.start('a');
    expect(guard.output, LiveOutput.direct);
    expect(look(), PictureAction.none);
    for (var i = 0; i < 20; i++) {
      expect(look(picture: true), PictureAction.none);
    }
    expect(guard.output, LiveOutput.direct);
  });

  test('a slow connection is not the chip\'s fault', () {
    guard.start('a');
    for (var i = 0; i < 60; i++) {
      expect(look(buffered: 0.4), PictureAction.none);
      expect(look(hasVideo: false, buffered: 0), PictureAction.none);
    }
    expect(guard.output, LiveOutput.direct);
  });

  test('an empty buffer interrupts the sequence of failed checks', () {
    guard.start('a');
    for (var i = 0; i < 10; i++) {
      expect(look(), PictureAction.none);
      expect(look(buffered: 0), PictureAction.none);
    }
    expect(guard.output, LiveOutput.direct);
  });

  test('a radio has no picture to wait for', () {
    guard.start('radio');
    for (var i = 0; i < 60; i++) {
      expect(look(hasVideo: false), PictureAction.none);
    }
  });

  test('loaded for three seconds and still nothing: the processor', () {
    guard.start('a');
    expect(look(), PictureAction.none);
    expect(look(), PictureAction.none);
    expect(look(), PictureAction.software);
    expect(guard.output, LiveOutput.software);
    // Said once.
    expect(look(), PictureAction.none);
  });

  test('the player gave up on the picture: no need to wait for more', () {
    guard.start('a');
    // Once can be a stream being opened, its tracks not chosen yet.
    expect(look(dropped: true, buffered: 0.2), PictureAction.none);
    expect(look(dropped: true, buffered: 0.2), PictureAction.software);
    expect(guard.output, LiveOutput.software);
  });

  test('looks without a picture only count in a row', () {
    guard.start('a');
    for (var i = 0; i < 10; i++) {
      expect(look(dropped: true), PictureAction.none);
      expect(look(picture: true), PictureAction.none);
    }
    expect(guard.output, LiveOutput.direct);
  });

  test('a picture lost on the way: opened again, then the processor', () {
    guard.start('a');
    look(picture: true);
    look(dropped: true);
    expect(look(dropped: true), PictureAction.reopen);
    guard.start('a');
    expect(guard.output, LiveOutput.direct);
    look(picture: true);
    look(dropped: true);
    expect(look(dropped: true), PictureAction.software);
  });

  test('losses hours apart are not a sick channel', () {
    guard.start('a');
    for (var loss = 0; loss < 4; loss++) {
      for (var i = 0; i < LiveOutputGuard.steadyLooks; i++) {
        look(picture: true);
      }
      look(dropped: true);
      expect(look(dropped: true), PictureAction.reopen);
      guard.start('a');
    }
    expect(guard.output, LiveOutput.direct);
  });

  test('another channel starts on the chip again', () {
    guard.start('good');
    look(picture: true);
    fail('odd');
    guard.start('good');
    expect(guard.output, LiveOutput.direct);
    guard.start('odd'); // remembered: no second wait
    expect(guard.output, LiveOutput.software);
  });

  test('two channels refused and none ever shown: this device\'s chip', () {
    fail('a');
    guard.start('b');
    expect(guard.output, LiveOutput.direct);
    fail('b');
    guard.start('c');
    expect(guard.output, LiveOutput.software);
  });

  test('once the chip has worked, refusals only count for their channel', () {
    guard.start('good');
    look(picture: true);
    for (final odd in ['a', 'b', 'c']) {
      fail(odd);
    }
    guard.start('d');
    expect(guard.output, LiveOutput.direct);
  });
}
