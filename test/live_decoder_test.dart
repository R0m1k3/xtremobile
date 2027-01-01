import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_decoder.dart';

void main() {
  test('the chip or software, never the copy through memory', () {
    // Green or scrambled picture on Amlogic chips (Fire TV Cube), and the
    // player takes it for a good one.
    expect(liveHwdec.split(','), ['mediacodec']);
  });

  group('identifying a stream joined in the middle', () {
    final options = {
      for (final option in liveProbe.split(','))
        option.split('=').first: int.parse(option.split('=').last),
    };

    test('holds a whole group of pictures of a « RAW » channel', () {
      // 1080p60 at 20 Mbit/s in a 22 Mbit/s stream, a keyframe every 2 s:
      // with less, half of the zaps start without the picture's size.
      const bytesPerSecond = 22000000 / 8;
      expect(options['probesize'], greaterThan(2 * bytesPerSecond));
      expect(options['analyzeduration'], greaterThan(2 * 1000000));
    });

    test('a track that never speaks does not hold the picture back', () {
      expect(options['analyzeduration'], lessThanOrEqualTo(3 * 1000000));
      expect(options['probesize'], lessThanOrEqualTo(6000000));
    });
  });
}
