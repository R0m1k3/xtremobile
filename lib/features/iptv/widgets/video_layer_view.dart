import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show VideoParams;
import 'package:xtremobile/features/iptv/services/video_layer.dart';

/// The picture is already behind Flutter. Only text subtitles are drawn here,
/// including in software mode, just as with media_kit's Video widget.
class VideoLayerView extends StatefulWidget {
  const VideoLayerView({
    super.key,
    required this.layer,
    required this.pictures,
    required this.subtitles,
    required this.fit,
    this.initialPicture,
    this.initialSubtitles,
  });

  final VideoLayer layer;
  final Stream<VideoParams> pictures;
  final Stream<List<String>> subtitles;
  final BoxFit fit;
  final VideoParams? initialPicture;
  final List<String>? initialSubtitles;

  @override
  State<VideoLayerView> createState() => _VideoLayerViewState();
}

class _VideoLayerViewState extends State<VideoLayerView> {
  Size _picture = Size.zero;
  StreamSubscription<VideoParams>? _subscription;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(VideoLayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pictures != oldWidget.pictures) {
      _subscription?.cancel();
      _listen();
    }
  }

  void _listen() {
    _picture = _size(widget.initialPicture) ?? _picture;
    _subscription = widget.pictures.listen((params) {
      final size = _size(params);
      if (size != null && size != _picture) setState(() => _picture = size);
    });
  }

  Size? _size(VideoParams? params) {
    final width = params?.dw ?? params?.w ?? 0;
    final height = params?.dh ?? params?.h ?? 0;
    if (width <= 0 || height <= 0) return null;
    return Size(width.toDouble(), height.toDouble());
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen =
        MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    widget.layer.place(pictureRect(screen, _picture, widget.fit));
    return StreamBuilder<List<String>>(
      stream: widget.subtitles,
      initialData: widget.initialSubtitles,
      builder: (context, snapshot) {
        final text = (snapshot.data ?? const <String>[])
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .join('\n');
        if (text.isEmpty) return const SizedBox.expand();
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(48, 0, 48, 32),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                backgroundColor: Color(0xCC000000),
                fontSize: 22,
                height: 1.3,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        );
      },
    );
  }
}
