import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How the picture of a live channel reaches the TV's screen.
enum LiveOutput {
  /// The video chip decodes and writes the picture on the screen itself.
  direct,

  /// The processor decodes, the picture is drawn at the same place.
  software,
}

/// What to do after a look at the picture of a live channel.
enum PictureAction {
  none,

  /// The picture was there and is gone: open the stream again.
  reopen,

  /// The chip shows nothing for this channel: open it again, decoded by the
  /// processor ([LiveOutputGuard.output] has changed).
  software,
}

/// Chooses how each live channel is shown and notices when the video chip
/// shows nothing. In that mode the player has no second way of its own: the
/// sound goes on over a black screen.
///
/// Looked at every second until the picture is there, then from time to time.
class LiveOutputGuard {
  /// Give the decoder time to reach a keyframe (often 2 s apart).
  static const double enough = 2.5;

  /// Looks in a row without a picture, that much being loaded.
  static const int blindLooks = 3;

  /// The same when the player says it gave up. Not at the first look: the
  /// tracks of a stream being opened are known a moment before one is chosen.
  static const int droppedLooks = 2;

  /// Looks with a picture after which a loss is forgotten (about 5 min).
  static const int steadyLooks = 30;

  /// Channels refused before any has worked, from which the chip itself is
  /// to blame and the others are no longer tried on it.
  static const int refusedForAll = 2;

  final Set<String> _refused = {};
  bool _hasWorked = false;

  String? _channel;
  int _blind = 0;
  int _shown = 0;
  bool _lost = false;

  LiveOutput get output => _refused.contains(_channel) ||
          (!_hasWorked && _refused.length >= refusedForAll)
      ? LiveOutput.software
      : LiveOutput.direct;

  /// [channel] is about to be opened, for the first time or again.
  void start(String channel) {
    if (channel != _channel) _lost = false;
    _channel = channel;
    _blind = 0;
    _shown = 0;
  }

  /// [hasVideo]: the stream has a picture. [picture]: it is on screen.
  /// [dropped]: the player gave up on it and only plays the sound.
  /// [buffered]: seconds of stream loaded ahead.
  PictureAction sample({
    required bool hasVideo,
    required bool picture,
    required bool dropped,
    required double buffered,
  }) {
    final channel = _channel;
    if (channel == null || output == LiveOutput.software) {
      return PictureAction.none;
    }
    if (picture) {
      _hasWorked = true;
      _blind = 0;
      if (++_shown >= steadyLooks) _lost = false;
      return PictureAction.none;
    }
    if (!hasVideo || (!dropped && buffered < enough)) {
      _blind = 0;
      return PictureAction.none;
    }
    if (++_blind < (dropped ? droppedLooks : blindLooks)) {
      return PictureAction.none;
    }
    if (_shown > 0 && !_lost) {
      _lost = true;
      return PictureAction.reopen;
    }
    _refused.add(channel);
    return PictureAction.software;
  }
}

/// One for the whole run of the app: a refused channel is not tried again on
/// the chip each time it comes back.
final liveOutputGuardProvider = Provider<LiveOutputGuard>(
  (ref) => LiveOutputGuard(),
);
