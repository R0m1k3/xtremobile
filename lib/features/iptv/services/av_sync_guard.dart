/// What the player should do after a measure of the gap between sound and
/// picture.
enum AvSyncAction {
  none,

  /// The picture stays late: let the decoder skip frames to catch up.
  dropLateFrames,

  /// The picture caught up: every frame is shown again.
  showAllFrames,

  /// Still far apart after that: open the stream again, once.
  reload,
}

/// Watches the gap between sound and picture of a live channel, measured
/// every few seconds, and escalates only when it lasts: a gap right after a
/// zap or a network hiccup closes by itself.
class AvSyncGuard {
  /// Below this (seconds) the gap is not seen.
  static const double tolerated = 0.4;

  /// From this (seconds) lips and voice are plainly apart.
  static const double severe = 1.0;

  /// Late measures in a row before frames are dropped.
  static const int lateBeforeDrop = 2;

  /// Severe measures in a row, frames already dropped, before the reload.
  static const int severeBeforeReload = 3;

  int _late = 0;
  int _severe = 0;
  bool _dropping = false;
  bool _released = false;
  bool _reloaded = false;

  /// Whether the decoder was told to skip late frames on this channel.
  bool get dropping => _dropping;

  /// [gap] is the player's own measure in seconds (either sign), null when
  /// it has none (no sound, no picture yet).
  AvSyncAction sample(double? gap) {
    if (gap == null || gap.isNaN) return AvSyncAction.none;
    final apart = gap.abs();
    if (apart < tolerated) {
      _late = 0;
      _severe = 0;
      // Once per channel: a device that falls behind again is too slow for
      // it, and going back and forth would be seen more than the skips.
      if (_dropping && !_released) {
        _dropping = false;
        _released = true;
        return AvSyncAction.showAllFrames;
      }
      return AvSyncAction.none;
    }
    _late++;
    if (!_dropping) {
      if (_late < lateBeforeDrop) return AvSyncAction.none;
      _dropping = true;
      _severe = 0;
      return AvSyncAction.dropLateFrames;
    }
    if (apart < severe) {
      _severe = 0;
      return AvSyncAction.none;
    }
    _severe++;
    if (_severe < severeBeforeReload || _reloaded) return AvSyncAction.none;
    _reloaded = true;
    _late = 0;
    _severe = 0;
    return AvSyncAction.reload;
  }

  /// Another channel: start again from nothing.
  void reset() {
    _late = 0;
    _severe = 0;
    _dropping = false;
    _released = false;
    _reloaded = false;
  }
}
