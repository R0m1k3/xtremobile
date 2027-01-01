import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show VideoParams;
import 'package:xtremobile/features/iptv/services/live_output_guard.dart';
import 'package:xtremobile/features/iptv/services/video_layer.dart';
import 'package:xtremobile/features/iptv/widgets/video_layer_view.dart';

void main() {
  final asked = <String>[];
  late StreamController<VideoParams> pictures;
  late StreamController<List<String>> subtitles;
  late VideoLayer layer;

  Future<void> show(WidgetTester tester, BoxFit fit) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VideoLayerView(
          layer: layer,
          pictures: pictures.stream,
          subtitles: subtitles.stream,
          fit: fit,
        ),
      ),
    );
  }

  setUp(() {
    asked.clear();
    pictures = StreamController.broadcast();
    subtitles = StreamController.broadcast();
    const channel = MethodChannel('xtremflow/video_layer');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'place') {
        asked.add(args.values.skip(1).join(' '));
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    layer = VideoLayer((_, __) async {}, patience: Duration.zero);
  });

  testWidgets('the whole screen, then the shape of the channel', (t) async {
    await t.runAsync(() => layer.prepare(LiveOutput.direct));
    await show(t, BoxFit.contain);
    expect(asked, ['0 0 1920 1080']);

    pictures.add(const VideoParams(w: 720, h: 576, dw: 768, dh: 576));
    await t.pumpAndSettle();
    expect(asked.last, '240 0 1440 1080');

    // Between two channels nothing is known: the last place stays.
    pictures.add(const VideoParams());
    await t.pumpAndSettle();
    expect(asked, hasLength(2));

    await show(t, BoxFit.cover);
    expect(asked.last, '0 -180 1920 1440');
    await show(t, BoxFit.fill);
    expect(asked.last, '0 0 1920 1080');
  });

  testWidgets('subtitles are drawn over the picture, then go', (t) async {
    await show(t, BoxFit.contain);
    expect(find.byType(Text), findsNothing);
    subtitles.add([' Bonjour ', '']);
    await t.pumpAndSettle();
    expect(find.text('Bonjour'), findsOneWidget);
    subtitles.add(['', '']);
    await t.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('nothing painted where the picture is', (t) async {
    await show(t, BoxFit.contain);
    expect(
      find.descendant(
        of: find.byType(VideoLayerView),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox || w is DecoratedBox || w is Material,
        ),
      ),
      findsNothing,
    );
  });
}
