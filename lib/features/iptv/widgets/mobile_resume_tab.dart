import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/models/vod_info.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/screens/mobile_global_search_screen.dart';
import 'package:xtremobile/features/iptv/screens/mobile_movie_detail_screen.dart';
import 'package:xtremobile/features/iptv/screens/mobile_series_detail_screen.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/widgets/channel_card.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';
import 'package:xtremobile/mobile/providers/library_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';
import 'package:xtremobile/mobile/widgets/adaptive_grid.dart';
import 'package:xtremobile/mobile/widgets/mobile_poster_card.dart';
import 'package:xtremobile/mobile/widgets/mobile_scaffold.dart';

/// « Reprendre »: what was started (films, episodes), the last channels
/// watched and « Ma liste », on one screen. Everything comes from the
/// device: it opens at once, with or without the provider.
class MobileResumeTab extends ConsumerStatefulWidget {
  const MobileResumeTab({super.key, required this.playlist});

  /// Index of this tab in the dashboard's stack.
  static const int tabIndex = 4;

  final PlaylistConfig playlist;

  @override
  ConsumerState<MobileResumeTab> createState() => _MobileResumeTabState();
}

class _MobileResumeTabState extends ConsumerState<MobileResumeTab> {
  /// Content id being opened (an episode needs its series first).
  String? _opening;

  PlaylistConfig get _playlist => widget.playlist;

  Future<void> _resume(String contentId, LibraryItem item) async {
    final position =
        ref.read(mobileWatchHistoryProvider).getResumePosition(contentId);
    final start = position > 0 ? Duration(seconds: position) : null;

    if (item.kind == LibraryItem.movie) {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => NativePlayerScreen(
            streamId: item.id,
            title: item.name,
            playlist: _playlist,
            streamType: model.StreamType.vod,
            containerExtension: item.extension,
            posterUrl: item.image,
            initialPosition: start,
          ),
        ),
      );
      return;
    }

    // An episode: its series gives the order of the episodes, so « Épisode
    // suivant » works as when it is opened from the series page.
    if (_opening != null) return;
    setState(() => _opening = contentId);
    List<model.Episode>? episodes;
    try {
      final service =
          await ref.read(mobileXtreamServiceProvider(_playlist).future);
      final info = await service.getSeriesInfo(item.seriesId);
      if (info != null) episodes = episodesInOrder(info);
    } catch (_) {
      // Without the list the episode still plays, alone.
    }
    if (!mounted) return;
    setState(() => _opening = null);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: item.id,
          title: item.name,
          playlist: _playlist,
          streamType: model.StreamType.series,
          containerExtension: item.extension,
          seriesId: item.seriesId,
          season: item.season,
          episodeNum: item.episodeNum,
          episodes: episodes,
          seriesName: item.seriesName,
          posterUrl: item.image,
          initialPosition: start,
        ),
      ),
    );
  }

  Future<void> _forget(String contentId, LibraryItem item) async {
    final name = item.seriesName.isNotEmpty ? item.seriesName : item.name;
    final ok = await showAppConfirm(
      context,
      title: 'Retirer de « En cours » ?',
      message: '« $name » reprendra depuis le début.',
      confirmLabel: 'Retirer',
    );
    if (!ok) return;
    ref
        .read(mobileWatchHistoryProvider.notifier)
        .clearResumePosition(contentId);
  }

  Future<void> _openChannel(LibraryItem item) async {
    var channels = <model.Channel>[];
    try {
      final service =
          await ref.read(mobileXtreamServiceProvider(_playlist).future);
      // The channel's group, for zapping. From memory or the disk copy.
      if (item.categoryId.isNotEmpty) {
        channels = await service.getLiveChannels(item.categoryId);
      }
    } catch (_) {}
    if (!mounted) return;
    final index = channels.indexWhere((c) => c.streamId == item.id);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: item.id,
          title: item.name,
          playlist: _playlist,
          streamType: model.StreamType.live,
          channels: index < 0 ? null : channels,
          initialIndex: index < 0 ? 0 : index,
        ),
      ),
    );
  }

  void _openListed(LibraryItem item) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => item.kind == LibraryItem.series
            ? MobileSeriesDetailScreen(
                playlist: _playlist,
                series: model.Series(
                  seriesId: item.id,
                  name: item.name,
                  cover: item.image,
                  categoryId: item.categoryId,
                  categoryName: '',
                  rating: item.rating,
                ),
              )
            : MobileMovieDetailScreen(
                playlist: _playlist,
                movie: model.VodItem(
                  streamId: item.id,
                  name: item.name,
                  streamIcon: item.image,
                  rating: item.rating,
                  categoryId: item.categoryId,
                  categoryName: '',
                  containerExtension:
                      item.extension.isEmpty ? 'mp4' : item.extension,
                ),
              ),
      ),
    );
  }

  Future<void> _unlist(LibraryItem item) async {
    final ok = await showAppConfirm(
      context,
      title: 'Retirer de ma liste ?',
      message: '« ${item.name} »',
      confirmLabel: 'Retirer',
    );
    if (ok) ref.read(libraryProvider.notifier).toggleMyList(item);
  }

  @override
  Widget build(BuildContext context) {
    final tv = FormFactors.of(context) == FormFactor.tv;
    final library = ref.watch(libraryProvider);
    final history = ref.watch(mobileWatchHistoryProvider);
    final inProgress =
        library.inProgressOf(_playlist.id, history.resumePositions);
    final channels = library.channelsOf(_playlist.id);
    final myList = library.myListOf(_playlist.id);

    final side = tv ? 48.0 : AdaptiveGrid.horizontalPadding;
    EdgeInsets section({double top = 0}) =>
        EdgeInsets.fromLTRB(side, top, side, 0);

    Widget heading(String title, int count) => SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 28, side, 12),
          sliver: SliverToBoxAdapter(child: SectionTitle(title, count: count)),
        );

    final empty = inProgress.isEmpty && channels.isEmpty && myList.isEmpty;

    // Touch screens: the way into the search over the whole app (on TV it
    // is the magnifier of the menu).
    final search = tv
        ? null
        : _SearchEntry(onTap: () => openGlobalSearch(context, _playlist));

    final Widget body = empty
        ? Column(
            children: [
              if (search != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 16, side, 0),
                  child: search,
                ),
              const Expanded(child: _Empty()),
            ],
          )
        : CustomScrollView(
            slivers: [
              if (search != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 16, side, 0),
                  sliver: SliverToBoxAdapter(child: search),
                ),
              if (inProgress.isNotEmpty) ...[
                heading('En cours', inProgress.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.posters(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final entry = inProgress[index];
                        final item = entry.value;
                        final position =
                            history.resumePositions[entry.key] ?? 0;
                        return MobilePosterCard(
                          title: item.seriesName.isNotEmpty
                              ? item.seriesName
                              : item.name,
                          imageUrl: item.image,
                          placeholderIcon: item.kind == LibraryItem.episode
                              ? Icons.layers_outlined
                              : Icons.movie_outlined,
                          progress: item.durationSeconds > 0
                              ? position / item.durationSeconds
                              : null,
                          caption: _opening == entry.key
                              ? 'Ouverture…'
                              : inProgressCaption(item, position),
                          captionAlwaysVisible: true,
                          autofocus: tv && index == 0,
                          onTap: () => _resume(entry.key, item),
                          onLongPress: () => _forget(entry.key, item),
                        );
                      },
                      childCount: inProgress.length,
                    ),
                  ),
                ),
              ],
              if (channels.isNotEmpty) ...[
                heading('Dernières chaînes', channels.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.categoryTiles(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => ChannelCard(
                        name: channels[index].name,
                        image: channels[index].image,
                        autofocus: tv && inProgress.isEmpty && index == 0,
                        onPressed: () => _openChannel(channels[index]),
                      ),
                      childCount: channels.length,
                    ),
                  ),
                ),
              ],
              if (myList.isNotEmpty) ...[
                heading('Ma liste', myList.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.posters(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = myList[index];
                        return MobilePosterCard(
                          title: item.name,
                          imageUrl: item.image,
                          placeholderIcon: item.kind == LibraryItem.series
                              ? Icons.layers_outlined
                              : Icons.movie_outlined,
                          caption: item.kind == LibraryItem.series
                              ? 'Série'
                              : 'Film',
                          autofocus: tv &&
                              inProgress.isEmpty &&
                              channels.isEmpty &&
                              index == 0,
                          onTap: () => _openListed(item),
                          onLongPress: () => _unlist(item),
                        );
                      },
                      childCount: myList.length,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          );

    final page = SafeArea(child: body);
    if (!tv) return page;
    // TV: Back goes up to the menu, then to the Direct tab.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop ||
            ref.read(mobileDashboardIndexProvider) !=
                MobileResumeTab.tabIndex) {
          return;
        }
        if (!TvMenu.focusIfAway()) {
          ref.read(mobileDashboardIndexProvider.notifier).state = 0;
        }
      },
      child: page,
    );
  }
}

/// « S2 · E5 · 12 min restantes », « 34 min restantes »; without a known
/// length, where it stopped: « à 34:12 ».
String inProgressCaption(LibraryItem item, int positionSeconds) {
  final parts = <String>[
    if (item.kind == LibraryItem.episode && item.season > 0)
      'S${item.season} E${item.episodeNum}',
  ];
  final left = item.durationSeconds - positionSeconds;
  if (item.durationSeconds > 0 && left > 0) {
    final minutes = (left / 60).ceil();
    parts.add(
      // Short on purpose: it sits under a poster a seventh of the screen
      // wide. After "S2 E5" the bare time left is enough.
      '${parts.isEmpty ? 'reste ' : ''}'
      '${minutes >= 60 ? formatDuration(minutes * 60) : '$minutes min'}',
    );
  } else if (positionSeconds > 0) {
    parts.add('à ${formatDuration(positionSeconds, clock: true)}');
  }
  return parts.join(' · ');
}

/// Every episode of a series in viewing order (season, then episode).
List<model.Episode> episodesInOrder(model.SeriesInfo info) {
  final seasons = info.episodes;
  final keys = seasons.keys.toList()
    ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
  return [
    for (final key in keys)
      ...([...seasons[key]!]
        ..sort((a, b) => a.episodeNum.compareTo(b.episodeNum))),
  ];
}

/// Looks like a search field, opens the search screen.
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              const SizedBox(width: 12),
              const Icon(Icons.search, size: 22, color: AppColors.textMuted),
              const SizedBox(width: 10),
              Text(
                'Chaîne, film ou série',
                style: AppTheme.body(fontSize: 16, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Rien à reprendre pour l\'instant',
                textAlign: TextAlign.center,
                style: AppTheme.display(fontSize: 22),
              ),
              const SizedBox(height: 12),
              Text(
                'Les films et les épisodes commencés, les dernières chaînes '
                'regardées et ta liste s\'affichent ici.\n'
                'Pour garder un film ou une série : ouvre sa fiche, puis '
                '« Ma liste ».',
                textAlign: TextAlign.center,
                style: AppTheme.body(
                  fontSize: 15,
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
