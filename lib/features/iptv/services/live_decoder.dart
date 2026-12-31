/// How live channels ask the device's video chip to decode.
///
/// `mediacodec` hands the picture straight to the screen's renderer, but only
/// works when that renderer supports it and is ready. `mediacodec-copy` goes
/// through memory and does not depend on it. The player tries them in order;
/// with a single one, its failure meant software decoding, too slow for
/// 1080p at 50 or 60 frames/s.
const String liveHwdec = 'mediacodec,mediacodec-copy';

/// Second try, the sturdier one first. Its value must differ from
/// [liveHwdec]: the player only starts its decoder again on a change.
const String liveHwdecRetry = 'mediacodec-copy,mediacodec';

/// Notices a live channel decoded in software and asks, once per channel, to
/// try the video chip again: a stream joined in the middle often starts with
/// a few damaged frames, enough for the player to give up on the chip.
class LiveDecoderGuard {
  bool _retried = false;

  /// [current] is the player's `hwdec-current`: the method in use, `no` in
  /// software, empty while nothing is decoded.
  bool shouldRetry(String current) {
    if (_retried || current != 'no') return false;
    _retried = true;
    return true;
  }

  /// Another channel, or the same one opened again.
  void reset() => _retried = false;
}
