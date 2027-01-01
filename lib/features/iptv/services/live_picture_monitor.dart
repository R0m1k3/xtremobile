import 'dart:async';

import 'package:xtremobile/features/iptv/services/live_output_guard.dart';

/// mpv can keep playing sound after a failed MediaCodec configuration.
/// Check the output itself: 'playing' and the input dimensions both become
/// available before the decoder has sent a single picture to the surface.
class LivePictureMonitor {
  LivePictureMonitor({
    required this.guard,
    required this.read,
    required this.hasVideo,
    required this.ready,
    required this.onFailure,
  });

  final LiveOutputGuard guard;
  final Future<String> Function(String) read;
  final bool Function() hasVideo;
  final bool Function() ready;
  final void Function(PictureAction) onFailure;
  Timer? _timer;
  int _run = 0;

  void cancel() {
    _timer?.cancel();
    _run++;
  }

  void watch() {
    cancel();
    if (guard.output == LiveOutput.direct) _schedule(_run);
  }

  void _schedule(int run, {bool stable = false}) {
    _timer = Timer(Duration(seconds: stable ? 10 : 1), () => _check(run));
  }

  Future<void> _check(int run) async {
    if (_run != run) return;
    if (!ready() || !hasVideo()) {
      // No surface, still finding tracks, or a radio station.
      guard.sample(hasVideo: false, picture: false, dropped: false, buffered: 0);
      _schedule(run);
      return;
    }
    bool picture;
    var dropped = false;
    var seconds = 0.0;
    try {
      dropped = (await read('current-tracks/video/id')).isEmpty;
      picture = !dropped && await read('vo-configured') == 'yes';
      if (!picture && !dropped) {
        seconds = double.tryParse(await read('demuxer-cache-duration')) ?? 0;
      }
    } catch (_) {
      // A property of the previous stream can disappear during a zap.
      if (_run == run) _schedule(run);
      return;
    }
    if (_run != run) return;
    if (!ready()) {
      _schedule(run);
      return;
    }
    final action = guard.sample(
      hasVideo: true,
      picture: picture,
      dropped: dropped,
      buffered: seconds,
    );
    if (action == PictureAction.none) {
      _schedule(run, stable: picture);
    } else {
      onFailure(action);
    }
  }
}
