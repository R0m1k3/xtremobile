import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/features/iptv/services/live_decoder.dart';
import 'package:xtremobile/features/iptv/services/live_output_guard.dart';

/// Sets a property of the player's engine (mpv).
typedef EngineSetter = Future<void> Function(String name, String value);

/// Where a picture of size [video] goes on [screen], in whole pixels: with
/// bars (contain), cut (cover, larger than the screen) or stretched (fill).
Rect pictureRect(Size screen, Size video, BoxFit fit) {
  if (video.isEmpty || fit == BoxFit.fill) return Offset.zero & screen;
  final x = screen.width / video.width;
  final y = screen.height / video.height;
  final scale = fit == BoxFit.cover ? math.max(x, y) : math.min(x, y);
  final width = (video.width * scale).roundToDouble();
  final height = (video.height * scale).roundToDouble();
  return Rect.fromLTWH(
    ((screen.width - width) / 2).roundToDouble(),
    ((screen.height - height) / 2).roundToDouble(),
    width,
    height,
  );
}

/// A surface of the TV's screen, under everything the app draws, where the
/// player shows its picture without going through the app.
///
/// This avoids the intermediate texture and its Android GPU interop. If
/// that path fails, a TV CPU can be too slow to decode 1080p at 50 or 60 fps.
///
/// One per player. The Android side is `VideoLayer.kt`; the app's view is
/// transparent on TV (`MainActivity.kt`), so the player's page must leave the
/// place of the picture unpainted.
class VideoLayer {
  VideoLayer(this._engine, {this.patience = const Duration(seconds: 3)});

  static const MethodChannel _channel = MethodChannel('xtremflow/video_layer');

  /// Layers on screen, by id.
  static final Map<int, VideoLayer> _layers = {};
  static int _lastId = 0;

  /// Phones keep the usual texture path.
  static bool get supported =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      FormFactors.isTv;

  final EngineSetter _engine;

  /// How long Android may take to give the surface.
  final Duration patience;

  int? _id;
  bool _closed = false;

  /// The surface as the engine must name it, 0 while there is none.
  int _address = 0;
  Size _size = Size.zero;
  Completer<void>? _arrival;

  /// The surface was lost since the engine was last told about it: whatever
  /// its address, the one there now is another.
  bool _lost = false;

  /// What the engine was last asked for, and whether it has the surface.
  LiveOutput? _output;
  bool _plugged = false;

  /// Do not count the time Android takes to recreate a surface as a
  /// decoder failure.
  bool get ready => !_closed && !_lost && _address != 0 && _plugged;

  Rect? _place;

  /// One change at a time, in the order they were asked.
  Future<void> _last = Future<void>.value();
  Future<T> _queued<T>(Future<T> Function() step) {
    final result = _last.then((_) => step());
    _last = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Readies the engine to show the next stream with [output]; false when
  /// there is no surface (or no longer), and nothing was changed.
  ///
  /// [stop] is called when a stream shown another way must be closed first.
  Future<bool> prepare(
    LiveOutput output, {
    Future<void> Function()? stop,
  }) =>
      _queued(() async {
        if (!_closed && _id == null) await _open();
        if (!_closed && _address == 0) await _waitForSurface();
        if (_closed || _address == 0) return false;
        if (_output != output) {
          if (_output != null) await stop?.call();
          if (_closed || _address == 0) return false;
          _output = output;
          await _plug();
        }
        return ready;
      });

  /// Puts the picture there (pixels of the screen, may exceed it).
  void place(Rect rect) {
    if (rect == _place || _closed) return;
    _place = rect;
    _sendPlace();
  }

  /// The engine lets go of the surface, then Android takes it back: the other
  /// way round, the chip would be writing to memory that is gone.
  Future<void> close() {
    if (_closed) return _last;
    _closed = true;
    _arrival?.complete();
    _arrival = null;
    return _queued(() async {
      if (_plugged) await _unplug();
      final id = _id;
      if (id == null) return;
      _layers.remove(id);
      await _call('close', {'id': id});
    });
  }

  Future<void> _open() async {
    final id = ++_lastId;
    _layers[id] = this;
    _channel.setMethodCallHandler(_onCall);
    if (!await _call('open', {'id': id})) {
      _layers.remove(id);
      return;
    }
    _id = id;
    _sendPlace();
  }

  Future<void> _waitForSurface() async {
    if (_id == null) return;
    final arrival = _arrival ??= Completer<void>();
    await arrival.future.timeout(patience, onTimeout: () {});
  }

  static Future<void> _onCall(MethodCall call) async {
    if (call.method != 'surface') return;
    final args = call.arguments as Map;
    _layers[args['id']]?._onSurface(
      args['address'] as int,
      Size(
        (args['width'] as int).toDouble(),
        (args['height'] as int).toDouble(),
      ),
    );
  }

  void _onSurface(int address, Size size) {
    if (_closed) return;
    final resized = size != _size;
    _address = address;
    _size = size;
    if (address == 0) {
      _lost = true;
    } else {
      _arrival?.complete();
      _arrival = null;
    }
    _queued(() async {
      if (_closed) return;
      if (_lost) {
        _lost = false;
        if (_plugged) await _unplug();
      }
      if (_address == 0 || _output == null) return;
      if (!_plugged) {
        await _plug();
      } else if (_output == LiveOutput.software && resized) {
        await _set('android-surface-size', _sizeOption);
      }
    });
  }

  String get _sizeOption => '${_size.width.toInt()}x${_size.height.toInt()}';

  /// Order matters: the output only reads the surface when it starts, and a
  /// picture track needs the output.
  Future<void> _plug() async {
    // Never pass wid=0 to mediacodec_embed, even if Android calls back
    // while a property is being set. The JNI reference lives until close.
    final address = _address;
    if (address == 0 || _closed) return;
    await _set('vo', 'null');
    await _set('wid', '$address');
    await _set('hwdec-codecs', 'h264,hevc,mpeg2video,mpeg4,vp8,vp9,av1');
    if (_output == LiveOutput.direct) {
      await _set('hwdec', liveHwdec);
      await _set('vo', 'mediacodec_embed');
    } else {
      await _set('hwdec', 'no');
      await _set('gpu-context', 'android');
      await _set('opengl-es', 'yes');
      await _set('android-surface-size', _sizeOption);
      // The surface already has the shape of the picture ([place]).
      await _set('keepaspect', 'no');
      await _set('vo', 'gpu');
    }
    await _set('vid', 'auto');
    _plugged = true;
  }

  Future<void> _unplug() async {
    await _set('vid', 'no');
    await _set('vo', 'null');
    await _set('wid', '0');
    _plugged = false;
  }

  /// A player closed in the meantime refuses every property: nothing left to
  /// set, but the layer must still go.
  Future<void> _set(String name, String value) async {
    try {
      await _engine(name, value);
    } catch (e) {
      debugPrint('VideoLayer: $name: $e');
    }
  }

  void _sendPlace() {
    final id = _id, rect = _place;
    if (id == null || rect == null) return;
    unawaited(
      _call('place', {
        'id': id,
        'left': rect.left.toInt(),
        'top': rect.top.toInt(),
        'width': rect.width.toInt(),
        'height': rect.height.toInt(),
      }),
    );
  }

  Future<bool> _call(String method, Map<String, int> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
      return true;
    } catch (e) {
      debugPrint('VideoLayer: $method: $e');
      return false;
    }
  }
}
