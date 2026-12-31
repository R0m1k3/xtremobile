import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_decoder.dart';

void main() {
  test('both hardware methods are tried before software', () {
    expect(
      liveHwdec.split(','),
      containsAllInOrder(['mediacodec', 'mediacodec-copy']),
    );
    expect(liveHwdecRetry, isNot(liveHwdec));
    expect(liveHwdecRetry.split(',').first, 'mediacodec-copy');
  });

  test('software: the chip is tried again, once per channel', () {
    final guard = LiveDecoderGuard();
    expect(guard.shouldRetry(''), isFalse); // nothing decoded yet
    expect(guard.shouldRetry('no'), isTrue);
    expect(guard.shouldRetry('no'), isFalse);
    guard.reset();
    expect(guard.shouldRetry('no'), isTrue);
  });

  test('hardware: nothing to do', () {
    final guard = LiveDecoderGuard();
    expect(guard.shouldRetry('mediacodec'), isFalse);
    expect(guard.shouldRetry('mediacodec-copy'), isFalse);
  });
}
