import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/services/northlive_service.dart';
import 'package:xtremobile/features/iptv/services/sport_service.dart';
import 'package:xtremobile/features/iptv/widgets/channel_preview.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';

/// NorthLive's French channels, laid out like a Direct group: the list, and
/// on TV the panel with the muted preview of the focused channel.
///
/// Only channels found alive are listed. While the screen is open the app
/// checks the others in the background; they appear as they pass.
///
/// [sport]: the same screen for the Sport channels (gtazero.click).
class NorthliveScreen extends ConsumerStatefulWidget {
  const NorthliveScreen({
    super.key,
    required this.playlist,
    this.sport = false,
  });

  final bool sport;

  /// The current Xtream playlist: the player needs one, NorthLive ignores it.
  final PlaylistConfig playlist;

  @override
  ConsumerState<NorthliveScreen> createState() => _NorthliveScreenState();
}

class _NorthliveScreenState extends ConsumerState<NorthliveScreen> {
  static const _tvPadding = EdgeInsets.fromLTRB(48, 32, 48, 28);

  final _previewKey = GlobalKey<ChannelPreviewState>();
  final _focused = ValueNotifier<model.Channel?>(null);
  late final NorthliveHealthNotifier _health = ref.read(
    northliveHealthProvider.notifier,
  );
  bool _refreshing = false;

  /// Sport: a fixed list, nothing to download.
  late final _sportCatalog = AsyncData(
    NorthliveCatalog(channels: sportChannels, fetchedAt: DateTime.now()),
  );

  @override
  void initState() {
    super.initState();
    if (widget.sport) {
      _health.check(sportChannels);
      return;
    }
    ref.listenManual<AsyncValue<NorthliveCatalog>>(northliveCatalogProvider, (
      _,
      next,
    ) {
      final c = next.valueOrNull;
      if (c != null) _health.check(c.channels);
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _health.stop();
    _focused.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await ref.read(northliveCatalogProvider.notifier).refresh();
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _play(List<model.Channel> channels, int index) async {
    // The preview's stream and the checks give way to the player.
    await _previewKey.currentState?.release();
    _health.paused = true;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NativePlayerScreen(
          streamId: channels[index].streamId,
          title: channels[index].name,
          playlist: widget.playlist,
          streamType: model.StreamType.live,
          channels: channels,
          initialIndex: index,
          northlive: true,
        ),
      ),
    );
    _health.paused = false;
    _previewKey.currentState?.resume();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<NorthliveCatalog> catalog = widget.sport
        ? _sportCatalog
        : ref.watch(northliveCatalogProvider);
    final health = ref.watch(northliveHealthProvider);
    final tv = FormFactors.isTv;

    final body = catalog.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => const _Message(
        'NorthLive injoignable.\nVérifiez la connexion puis réessayez.',
      ),
      data: (c) {
        final channels = [
          for (final ch in c.channels)
            if (health[ch.streamId]?.alive == true) ch.toChannel(),
        ];
        final done = c.channels
            .where((ch) => health[ch.streamId] != null)
            .length;
        final checking = done < c.channels.length;
        final count = channels.length == 1
            ? '1 chaîne'
            : '${channels.length} chaînes';
        final meta = checking
            ? '$count · vérification $done/${c.channels.length}'
            : count;
        final Widget content = channels.isEmpty
            ? _Message(
                checking
                    ? 'Recherche des chaînes en ligne…'
                    : 'Aucune chaîne en ligne pour le moment.',
                busy: checking,
              )
            : tv
            ? _tvContent(channels)
            : _list(channels, tv: false);
        return tv
            ? Padding(
                padding: _tvPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _header(meta, tv),
                    const SizedBox(height: 12),
                    Expanded(child: content),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                    child: _header(meta, tv),
                  ),
                  Expanded(child: content),
                ],
              );
      },
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: body),
    );
  }

  Widget _header(String meta, bool tv) {
    return Row(
      children: [
        if (!tv)
          IconButton(
            tooltip: 'Retour',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.maybePop(context),
          ),
        Expanded(
          child: Row(
            children: [
              Text(
                widget.sport ? 'Sport' : 'NorthLive',
                style: AppTheme.display(fontSize: tv ? 28 : 24),
              ),
              const SizedBox(width: 16),
              Flexible(
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.body(
                    fontSize: 15,
                    color: AppColors.textMuted,
                    fontFeatures: AppTheme.tabular,
                  ),
                ),
              ),
            ],
          ),
        ),
        // TV: the list renews itself every day, no button to reach.
        if (!tv && !widget.sport)
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _refreshing ? null : _refresh,
            icon: _refreshing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, color: AppColors.textSecondary),
          ),
      ],
    );
  }

  Widget _list(List<model.Channel> channels, {required bool tv}) {
    return ListView.separated(
      clipBehavior: tv ? Clip.none : Clip.hardEdge,
      padding: tv ? EdgeInsets.zero : const EdgeInsets.fromLTRB(4, 0, 4, 24),
      itemCount: channels.length,
      separatorBuilder: (_, __) => tv
          ? const SizedBox(height: 4)
          : const Divider(height: 1, indent: 12, endIndent: 12),
      itemBuilder: (context, i) {
        final channel = channels[i];
        return ChannelRow(
          key: ValueKey('nl-${channel.streamId}'),
          playlist: widget.playlist,
          channel: channel,
          dense: tv,
          autofocus: tv && i == 0,
          isFavorite: false,
          onFocus: tv ? () => _focused.value = channel : null,
          onPressed: () => _play(channels, i),
          onLongPress: () {},
        );
      },
    );
  }

  /// Same layout as a Direct group on TV: list on the left, the focused
  /// channel's panel and preview on the right.
  Widget _tvContent(List<model.Channel> channels) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 480,
          // Cut at the top and bottom only: the lit row grows past the
          // list's sides.
          child: ClipRect(
            clipper: const _VerticalClip(),
            child: _list(channels, tv: true),
          ),
        ),
        const SizedBox(width: 24),
        Expanded(
          child: RepaintBoundary(
            child: ValueListenableBuilder<model.Channel?>(
              valueListenable: _focused,
              builder: (context, value, _) {
                final focused =
                    value != null &&
                        channels.any((c) => c.streamId == value.streamId)
                    ? value
                    : channels.first;
                return NowPanel(
                  playlist: widget.playlist,
                  channel: focused,
                  preview: ChannelPreview(
                    key: _previewKey,
                    playlist: widget.playlist,
                    channel: focused,
                    // A token is asked for each channel: wait for the focus
                    // to settle a bit longer than on Xtream.
                    settle: const Duration(milliseconds: 400),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Clips above and below only; leaves room on the sides for the lit row.
class _VerticalClip extends CustomClipper<Rect> {
  const _VerticalClip();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-48, 0, size.width + 48, size.height);

  @override
  bool shouldReclip(_VerticalClip oldClipper) => false;
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.busy = false});
  final String text;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
            ],
            Text(
              text,
              textAlign: TextAlign.center,
              style: AppTheme.body(
                fontSize: 16,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
