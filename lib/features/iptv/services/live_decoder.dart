/// How live channels are decoded: by the device's video chip, or in software
/// when the player cannot use it.
///
/// Never `mediacodec-copy`, where the chip's pictures go through memory: on
/// Amlogic chips (every Fire TV Cube) they come out green or scrambled, and
/// on Fire TV sticks their lines can be shifted. The player takes them for
/// good pictures, so it would never fall back by itself.
const String liveHwdec = 'mediacodec';

/// How much of a live stream or a recording is read, at most, to find out
/// what it holds.
///
/// Both are joined in the middle, and the size of the picture only comes with
/// the next keyframe, every 2 s on most channels: 5.5 MB on a « RAW » one at
/// 22 Mbit/s. With less, the video chip is opened without knowing the size
/// and can refuse the channel. An ordinary channel stops long before.
const String liveProbe = 'analyzeduration=3000000,probesize=6000000';

/// Only video errors belong in the technical details. A stream address can
/// contain the account in its path, even when it has no query string.
String? decoderError(String prefix, String text) {
  if (!const {'vd', 'vo', 'vf', 'ffmpeg/video'}.contains(prefix) &&
      !prefix.startsWith('vo/') && !prefix.startsWith('vf/')) {
    return null;
  }
  final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (line.isEmpty) return null;
  return line.replaceAll(RegExp(r'\S*://\S+'), '…');
}
