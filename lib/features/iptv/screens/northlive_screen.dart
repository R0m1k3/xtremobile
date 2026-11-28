import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/utils/group_label.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/services/northlive_service.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';

/// NorthLive channels, grouped by country. While the screen is open the app
/// checks the channels in the background (the opened country first) and
/// hides the ones whose streams are dead; tapping one opens the usual player.
class NorthliveScreen extends ConsumerStatefulWidget {
  const NorthliveScreen({super.key, required this.playlist});

  /// The current Xtream playlist: the player needs one, NorthLive ignores it.
  final PlaylistConfig playlist;

  @override
  ConsumerState<NorthliveScreen> createState() => _NorthliveScreenState();
}

class _NorthliveScreenState extends ConsumerState<NorthliveScreen> {
  static const _tvPadding = EdgeInsets.fromLTRB(48, 32, 48, 28);

  String? _group;
  bool _refreshing = false;
  late final NorthliveHealthNotifier _health =
      ref.read(northliveHealthProvider.notifier);

  @override
  void initState() {
    super.initState();
    ref.listenManual<AsyncValue<NorthliveCatalog>>(
      northliveCatalogProvider,
      (_, next) => _check(next.valueOrNull),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _health.stop();
    super.dispose();
  }

  /// Background checks: every channel, the opened country's first.
  void _check(NorthliveCatalog? c) {
    if (c == null) return;
    _health.check(
      c.channels,
      first: [
        for (final ch in c.channels)
          if (ch.group == _group) ch,
      ],
    );
  }

  void _open(String? group) {
    setState(() => _group = group);
    if (group != null) _check(ref.read(northliveCatalogProvider).valueOrNull);
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await ref.read(northliveCatalogProvider.notifier).refresh();
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _play(List<NorthliveChannel> group, int index) async {
    final channels = [for (final c in group) c.toChannel()];
    _health.paused = true;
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
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(northliveCatalogProvider);
    final health = ref.watch(northliveHealthProvider);
    bool visible(NorthliveChannel c) => health[c.streamId]?.alive != false;
    final tv = FormFactors.isTv;
    final body = catalog.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _Message(
        'NorthLive injoignable.\nVérifiez la connexion puis réessayez.',
      ),
      data: (c) {
        final groups = c.groups(visible);
        if (groups.isEmpty) {
          return const _Message('Aucune chaîne en ligne pour le moment.');
        }
        final group = _group == null
            ? null
            : groups.where((g) => g.key == _group).firstOrNull;
        return group == null
            ? _groups(c, groups, health, tv)
            : _channels(group.key, group.value, tv);
      },
    );

    return PopScope(
      canPop: _group == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(null);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(child: body),
      ),
    );
  }

  // ─── Header ────────────────────────────────────────────────────────────────

  Widget _header(String title, String meta, bool tv, {bool back = false}) {
    return Row(
      children: [
        if (!tv)
          IconButton(
            tooltip: 'Retour',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => back ? _open(null) : Navigator.maybePop(context),
          ),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.display(fontSize: tv ? 28 : 24),
                ),
              ),
              const SizedBox(width: 16),
              Text(
                meta,
                style: AppTheme.body(
                  fontSize: 15,
                  color: AppColors.textMuted,
                  fontFeatures: AppTheme.tabular,
                ),
              ),
            ],
          ),
        ),
        // TV: the list renews itself every day, no button to reach.
        if (!back && !tv)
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

  /// « 812 chaînes · 340/929 vérifiées » until every channel is checked.
  String _updated(
    NorthliveCatalog c,
    List<MapEntry<String, List<NorthliveChannel>>> groups,
    Map<String, NorthliveHealth> health,
  ) {
    final shown = groups.fold<int>(0, (n, g) => n + g.value.length);
    final checked = c.channels.where((ch) => health[ch.streamId] != null);
    final done = checked.length;
    final total = c.channels.length;
    return done >= total
        ? '$shown chaînes en ligne'
        : '$shown chaînes · $done/$total vérifiées';
  }

  // ─── Groups (countries) ────────────────────────────────────────────────────

  /// The channel count goes where Xtream groups show their country.
  static GroupLabel _label(String name, int count) => GroupLabel(
        name: name,
        country: count == 1 ? '1 chaîne' : '$count chaînes',
      );

  Widget _groups(
    NorthliveCatalog c,
    List<MapEntry<String, List<NorthliveChannel>>> groups,
    Map<String, NorthliveHealth> health,
    bool tv,
  ) {
    final meta = _updated(c, groups, health);
    if (tv) {
      return CustomScrollView(
        clipBehavior: Clip.hardEdge,
        slivers: [
          SliverPadding(
            padding: _tvPadding.copyWith(bottom: 16),
            sliver: SliverToBoxAdapter(
              child: _header('NorthLive', meta, tv),
            ),
          ),
          SliverPadding(
            padding: _tvPadding.copyWith(top: 0),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisExtent: 80,
                mainAxisSpacing: 12,
                crossAxisSpacing: 16,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  final g = groups[i];
                  return TvGroupCard(
                    key: ValueKey('nl-group-${g.key}'),
                    label: _label(g.key, g.value.length),
                    autofocus: i == 0,
                    onPressed: () => _open(g.key),
                    onLongPress: () {},
                  );
                },
                childCount: groups.length,
              ),
            ),
          ),
        ],
      );
    }
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
          sliver: SliverToBoxAdapter(
            child: _header('NorthLive', '', tv),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverToBoxAdapter(
            child: Text(
              meta,
              style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
          sliver: SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final g = groups[i];
              return GroupRow(
                key: ValueKey('nl-group-${g.key}'),
                label: _label(g.key, g.value.length),
                onTap: () => _open(g.key),
                onLongPress: () {},
              );
            },
          ),
        ),
      ],
    );
  }

  // ─── Channels of a group ───────────────────────────────────────────────────

  Widget _channels(String name, List<NorthliveChannel> group, bool tv) {
    final meta = group.length == 1 ? '1 chaîne' : '${group.length} chaînes';
    final list = ListView.separated(
      clipBehavior: tv ? Clip.none : Clip.hardEdge,
      padding: tv ? EdgeInsets.zero : const EdgeInsets.fromLTRB(4, 0, 4, 24),
      itemCount: group.length,
      separatorBuilder: (_, __) => tv
          ? const SizedBox(height: 4)
          : const Divider(height: 1, indent: 12, endIndent: 12),
      itemBuilder: (context, i) {
        final channel = group[i].toChannel();
        return ChannelRow(
          key: ValueKey('nl-${channel.streamId}'),
          playlist: widget.playlist,
          channel: channel,
          dense: tv,
          autofocus: tv && i == 0,
          isFavorite: false,
          onPressed: () => _play(group, i),
          onLongPress: () {},
        );
      },
    );

    if (!tv) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
            child: _header(name, meta, tv, back: true),
          ),
          Expanded(child: list),
        ],
      );
    }
    return Padding(
      padding: _tvPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(name, meta, tv, back: true),
          const SizedBox(height: 12),
          Expanded(
            child: Focus(
              // ◀ goes back to the countries.
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                  _open(null);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: SizedBox(width: 560, child: list),
            ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: AppTheme.body(fontSize: 16, color: AppColors.textSecondary),
        ),
      ),
    );
  }
}
