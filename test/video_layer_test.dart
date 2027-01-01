import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/live_output_guard.dart';
import 'package:xtremobile/features/iptv/services/video_layer.dart';

const _channel = MethodChannel('xtremflow/video_layer');

/// What the Android side is asked and what the engine is told, in one list:
/// the order between the two matters as much as the values.
class _Device {
  final List<String> log = [];
  final Map<String, String> engine = {};
  bool gone = false;

  /// The layer last opened.
  int id = 0;

  /// Whether the surface comes as soon as the layer is open.
  bool surfaceAtOnce = true;
  bool refuses = false;

  TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void plug() {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      log.add([call.method, ...args.values].join(' '));
      if (call.method != 'open') return null;
      if (refuses) throw PlatformException(code: 'unsupported');
      id = args['id'] as int;
      if (surfaceAtOnce) scheduleMicrotask(() => surface(id));
      return null;
    });
  }

  void unplug() => _messenger.setMockMethodCallHandler(_channel, null);

  /// The surface of layer [id] exists (or is gone, with [address] 0).
  Future<void> surface(
    int id, {
    int address = 4242,
    int width = 1920,
    int height = 1080,
  }) =>
      _messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(
          MethodCall('surface', {
            'id': id,
            'address': address,
            'width': width,
            'height': height,
          }),
        ),
        (_) {},
      );

  Future<void> set(String name, String value) async {
    if (gone) throw AssertionError('[Player] has been disposed');
    log.add('$name=$value');
    engine[name] = value;
    // What makes the real engine crash: a picture output without a surface.
    final out = engine['vo'];
    if (out != null && out != 'null') {
      expect(engine['wid'], isNot('0'), reason: 'output without a surface');
      expect(engine['wid'], isNotNull, reason: 'output without a surface');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('place of the picture', () {
    const tv = Size(1920, 1080);

    test('a 16:9 channel fills the screen in every format', () {
      for (final fit in [BoxFit.contain, BoxFit.cover, BoxFit.fill]) {
        for (final video in const [Size(1920, 1080), Size(1280, 720)]) {
          expect(pictureRect(tv, video, fit), Offset.zero & tv);
        }
      }
    });

    test('a 4:3 channel: bars, cut, or stretched', () {
      const sd = Size(768, 576);
      expect(
        pictureRect(tv, sd, BoxFit.contain),
        const Rect.fromLTWH(240, 0, 1440, 1080),
      );
      expect(
        pictureRect(tv, sd, BoxFit.cover),
        const Rect.fromLTWH(0, -180, 1920, 1440),
      );
      expect(pictureRect(tv, sd, BoxFit.fill), Offset.zero & tv);
    });

    test('a scope film: bars above and below', () {
      expect(
        pictureRect(tv, const Size(1920, 800), BoxFit.contain),
        const Rect.fromLTWH(0, 140, 1920, 800),
      );
    });

    test('whole pixels, size not known yet: the whole screen', () {
      final r = pictureRect(tv, const Size(1024, 577), BoxFit.contain);
      for (final side in [r.left, r.top, r.width, r.height]) {
        expect(side, side.roundToDouble());
      }
      expect(pictureRect(tv, Size.zero, BoxFit.contain), Offset.zero & tv);
    });
  });

  group('layer', () {
    late _Device device;
    setUp(() => device = _Device()..plug());
    tearDown(() => device.unplug());

    test('the chip is plugged on the surface, output last', () async {
      final layer = VideoLayer(device.set);
      expect(await layer.prepare(LiveOutput.direct), isTrue);

      expect(device.log.first, 'open ${device.id}');
      final names = [
        for (final line in device.log)
          if (line.contains('=')) line.split('=').first,
      ];
      expect(names.first, 'vo');
      expect(names.indexOf('wid'), lessThan(names.lastIndexOf('vo')));
      expect(names.indexOf('hwdec'), lessThan(names.lastIndexOf('vo')));
      expect(names.last, 'vid');
      expect(device.engine['wid'], '4242');
      expect(device.engine['hwdec'], 'mediacodec');
      expect(device.engine['vo'], 'mediacodec_embed');
      expect(device.engine['vid'], 'auto');
      expect(device.engine['hwdec-codecs'], contains('mpeg2video'));
    });

    test('channel after channel: nothing is plugged again', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      var stops = 0;
      expect(
        await layer.prepare(LiveOutput.direct, stop: () async => stops++),
        isTrue,
      );
      expect(device.log, isEmpty);
      expect(stops, 0);
    });

    test('the processor draws on the same surface, and back', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      await layer.prepare(
        LiveOutput.software,
        stop: () async => device.log.add('stop'),
      );
      // The channel on screen first: changing the output under it would
      // have the processor decode it meanwhile.
      expect(device.log.take(2), ['stop', 'vo=null']);
      expect(device.log, isNot(contains(startsWith('open '))));
      expect(device.engine['hwdec'], 'no');
      expect(device.engine['vo'], 'gpu');
      expect(device.engine['gpu-context'], 'android');
      expect(device.engine['android-surface-size'], '1920x1080');
      // The surface already has the shape of the picture.
      expect(device.engine['keepaspect'], 'no');

      await layer.prepare(LiveOutput.direct);
      expect(device.engine['vo'], 'mediacodec_embed');
      expect(device.engine['hwdec'], 'mediacodec');
    });

    test('software: the engine follows the size of the surface', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.software);
      await device.surface(device.id, width: 1440);
      await pumpEventQueue();
      expect(device.engine['android-surface-size'], '1440x1080');
    });

    test('no surface: the caller is told, nothing is plugged', () async {
      device.surfaceAtOnce = false;
      final layer = VideoLayer(
        device.set,
        patience: const Duration(milliseconds: 20),
      );
      expect(await layer.prepare(LiveOutput.direct), isFalse);
      expect(device.engine['vo'], isNot('mediacodec_embed'));

      device.refuses = true;
      final refused = VideoLayer(device.set);
      expect(await refused.prepare(LiveOutput.direct), isFalse);
      expect(device.engine['vo'], isNot('mediacodec_embed'));
    });

    test('surface lost: the chip is closed first, plugged again after',
        () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      await device.surface(device.id, address: 0);
      await pumpEventQueue();
      expect(device.log, ['vid=no', 'vo=null', 'wid=0']);

      await device.surface(device.id, address: 777);
      await pumpEventQueue();
      expect(device.engine['wid'], '777');
      expect(device.engine['vo'], 'mediacodec_embed');
      expect(device.engine['vid'], 'auto');
    });

    test('lost and back at once, at the same address: still a new surface',
        () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      await Future.wait([
        device.surface(device.id, address: 0),
        device.surface(device.id),
      ]);
      await pumpEventQueue();
      expect(device.log.take(3), ['vid=no', 'vo=null', 'wid=0']);
      expect(device.engine['wid'], '4242');
      expect(device.engine['vo'], 'mediacodec_embed');
      expect(device.engine['vid'], 'auto');
    });

    test('closing: the engine lets go before Android takes it back', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      await layer.close();
      expect(device.log, ['vid=no', 'vo=null', 'wid=0', 'close ${device.id}']);

      // Late news of a layer that is gone.
      await device.surface(device.id);
      await pumpEventQueue();
      expect(device.engine['vo'], 'null');
      expect(await layer.prepare(LiveOutput.direct), isFalse);
      await layer.close();
      expect(device.log.where((l) => l.startsWith('close')), hasLength(1));
    });

    test('a player already gone does not keep the layer open', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.gone = true;
      await layer.close();
      expect(device.log.last, 'close ${device.id}');
    });

    test('closed while the surface is still on its way', () async {
      device.surfaceAtOnce = false;
      final layer = VideoLayer(device.set);
      final ready = layer.prepare(LiveOutput.direct);
      await pumpEventQueue();
      final closing = layer.close();
      await device.surface(device.id);
      await closing;
      expect(await ready, isFalse);
      expect(device.engine['vo'], isNot('mediacodec_embed'));
      expect(device.log.last, 'close ${device.id}');
    });

    test('surface lost while stopping: no output with a null address', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      final ready = await layer.prepare(
        LiveOutput.software,
        stop: () => device.surface(device.id, address: 0),
      );
      expect(ready, isFalse);
      await pumpEventQueue();
      expect(layer.ready, isFalse);
      expect(device.engine['vo'], 'null');
      await layer.close();
    });

    test('two players at once: each has its own surface', () async {
      final old = VideoLayer(device.set);
      await old.prepare(LiveOutput.direct);
      final other = _Device();
      device.unplug();
      other.plug();
      final next = VideoLayer(other.set);
      await next.prepare(LiveOutput.direct);
      await other.surface(device.id, address: 0); // the first one's
      await pumpEventQueue();
      expect(device.engine['vo'], 'null');
      expect(other.engine['vo'], 'mediacodec_embed');
      other.unplug();
    });

    test('only asked to move when the place changes', () async {
      final layer = VideoLayer(device.set);
      await layer.prepare(LiveOutput.direct);
      device.log.clear();
      const bars = Rect.fromLTWH(240, 0, 1440, 1080);
      layer
        ..place(bars)
        ..place(bars);
      await pumpEventQueue();
      expect(device.log, ['place ${device.id} 240 0 1440 1080']);
    });

    test('a place given before the surface exists is not lost', () async {
      final layer = VideoLayer(device.set)
        ..place(const Rect.fromLTWH(0, 140, 1920, 800));
      await layer.prepare(LiveOutput.direct);
      await pumpEventQueue();
      expect(device.log, contains('place ${device.id} 0 140 1920 800'));
    });
  });
}
