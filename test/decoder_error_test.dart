import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_decoder.dart';

void main() {
  test('what the decoder and the output say is kept', () {
    expect(
      decoderError('ffmpeg/video', 'h264_mediacodec: Failed to configure\n'),
      'h264_mediacodec: Failed to configure',
    );
    expect(decoderError('vd', 'Could not open codec.'), isNotNull);
    expect(decoderError('vo/mediacodec_embed', 'x'), isNotNull);
    expect(decoderError('vf', 'Cannot convert decoder output'), isNotNull);
  });

  test('network and sound are another matter', () {
    expect(decoderError('ffmpeg', 'tcp: Connection refused'), isNull);
    expect(decoderError('ffmpeg/audio', 'aac: error'), isNull);
    expect(decoderError('ad', 'Error decoding audio.'), isNull);
    expect(decoderError('cplayer', 'Failed to open http://h/u/p/1'), isNull);
  });

  test('an address holds the account: never on screen', () {
    final text = decoderError(
      'ffmpeg/video',
      'h264: opening http://host:8080/live/name/word/12.ts failed',
    );
    expect(text, 'h264: opening … failed');
  });

  test('nothing said, nothing shown', () {
    expect(decoderError('vd', '  \n'), isNull);
  });
}
