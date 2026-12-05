import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/models/vod_info.dart';
import 'package:xtremobile/core/services/system_bridge.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/theme/glass.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/utils/group_label.dart';
import 'package:xtremobile/core/utils/image_cache_config.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/widgets/action_pill.dart';
import 'package:xtremobile/mobile/providers/library_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';

/// A film's page (`get_vod_info`), kept while the app runs.
final vodInfoProvider =
    FutureProvider.family<VodInfo?, (PlaylistConfig, String)>(
  (ref, params) async {
    final (playlist, streamId) = params;
    final service = await ref.watch(
      mobileXtreamServiceProvider(playlist).future,
    );
    return service.getVodInfo(streamId);
  },
);

/// The film before it plays: what it is, how long, with whom; play, resume,
/// keep it in « Ma liste », watch its trailer.
///
/// Opens at once with what the list already knows (title, poster, rating);
/// the rest fills in when the provider answers.
class MobileMovieDetailScreen extends ConsumerWidget {
  const MobileMovieDetailScreen({
    super.key,
    required this.movie,
    required this.playlist,
  });

  final model.VodItem movie;
  final PlaylistConfig playlist;

  String get _title => GroupLabel.plain(movie.name);

  void _play(BuildContext context, WidgetRef ref, VodInfo? info,
      {required bool fromStart}) {
    final history = ref.read(mobileWatchHistoryProvider);
    final resume = history.getResumePosition(movie.streamId);
    if (fromStart) {
      // The player resumes by itself from a saved position.
      ref
          .read(mobileWatchHistoryProvider.notifier)
          .clearResumePosition(movie.streamId);
    }
    final extension = info != null && info.containerExtension.isNotEmpty
        ? info.containerExtension
        : movie.containerExtension;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: movie.streamId,
          title: _title,
          playlist: playlist,
          streamType: model.StreamType.vod,
          containerExtension: extension,
          posterUrl: movie.streamIcon,
          initialPosition:
              !fromStart && resume > 0 ? Duration(seconds: resume) : null,
        ),
      ),
    );
  }

  Future<void> _trailer(BuildContext context, String id) async {
    final opened =
        await SystemBridge.openUrl('https://www.youtube.com/watch?v=$id');
    if (opened || !context.mounted) return;
    await showAppDialog<void>(
      context,
      builder: (dialogContext) => AppDialog(
        title: 'Bande-annonce indisponible',
        message: 'Aucune application de cet appareil ne peut ouvrir la '
            'bande-annonce (YouTube ou un navigateur).',
        actions: [
          AppDialogButton(
            label: 'Fermer',
            primary: true,
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tv = FormFactors.of(context) == FormFactor.tv;
    final infoAsync = ref.watch(vodInfoProvider((playlist, movie.streamId)));
    final info = infoAsync.valueOrNull;
    final history = ref.watch(mobileWatchHistoryProvider);
    final resume = history.getResumePosition(movie.streamId);
    final inList = ref.watch(
      libraryProvider.select(
        (l) => l.inMyList(playlist.id, LibraryItem.movie, movie.streamId),
      ),
    );

    final rating =
        _rating(info?.rating.isNotEmpty == true ? info!.rating : movie.rating);
    final facts = [
      if (info != null && info.year.isNotEmpty) info.year,
      if (info != null && info.durationLabel.isNotEmpty) info.durationLabel,
      if (info != null && info.genre.isNotEmpty) info.genre,
    ].join(' · ');

    final actions = Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        ActionPill(
          icon: Icons.play_arrow_rounded,
          label: resume > 0
              ? 'Reprendre à ${formatDuration(resume, clock: true)}'
              : 'Lire',
          primary: true,
          autofocus: true,
          onPressed: () => _play(context, ref, info, fromStart: false),
        ),
        if (resume > 0)
          ActionPill(
            icon: Icons.replay_rounded,
            label: 'Depuis le début',
            onPressed: () => _play(context, ref, info, fromStart: true),
          ),
        ActionPill(
          icon: inList ? Icons.check_rounded : Icons.add_rounded,
          label: inList ? 'Dans ma liste' : 'Ma liste',
          active: inList,
          onPressed: () => ref.read(libraryProvider.notifier).toggleMyList(
                LibraryItem(
                  kind: LibraryItem.movie,
                  id: movie.streamId,
                  name: _title,
                  image: movie.streamIcon,
                  extension: movie.containerExtension,
                  rating: movie.rating,
                  categoryId: movie.categoryId,
                  playlistId: playlist.id,
                ),
              ),
        ),
        if (info != null &&
            info.trailerId.isNotEmpty &&
            SystemBridge.canOpenUrls)
          ActionPill(
            icon: Icons.smart_display_outlined,
            label: 'Bande-annonce',
            onPressed: () => _trailer(context, info.trailerId),
          ),
      ],
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.display(fontSize: tv ? 32 : 24, height: 1.15),
        ),
        if (facts.isNotEmpty || rating != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (rating != null) ...[
                const Icon(Icons.star_rounded,
                    size: 18, color: AppColors.ratingGold),
                const SizedBox(width: 4),
                Text(
                  rating,
                  style: AppTheme.body(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTheme.tabular,
                  ),
                ),
                if (facts.isNotEmpty) const SizedBox(width: 12),
              ],
              Flexible(
                child: Text(
                  facts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.body(
                    fontSize: 15,
                    color: AppColors.textSecondary,
                    fontFeatures: AppTheme.tabular,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        actions,
        const SizedBox(height: 24),
        _Plot(infoAsync: infoAsync, maxLines: tv ? 5 : null),
        if (info != null && info.cast.isNotEmpty) ...[
          const SizedBox(height: 16),
          _Credit(label: 'Avec', value: info.cast),
        ],
        if (info != null && info.director.isNotEmpty) ...[
          const SizedBox(height: 6),
          _Credit(label: 'Réalisation', value: info.director),
        ],
      ],
    );

    final poster = _Poster(url: movie.streamIcon, title: _title);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: AmbientBackground(
        child: SafeArea(
          child: tv
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(48, 40, 48, 28),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 220, child: poster),
                      const SizedBox(width: 40),
                      Expanded(child: details),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back),
                        color: AppColors.textPrimary,
                        tooltip: 'Retour',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Center(child: SizedBox(width: 160, child: poster)),
                    const SizedBox(height: 20),
                    details,
                  ],
                ),
        ),
      ),
    );
  }

  static String? _rating(String raw) {
    final value = double.tryParse(raw);
    if (value == null || value <= 0) return null;
    return value.toStringAsFixed(1).replaceAll('.', ',');
  }
}

class _Poster extends StatelessWidget {
  const _Poster({required this.url, required this.title});

  final String url;
  final String title;

  @override
  Widget build(BuildContext context) {
    Widget placeholder() => const ColoredBox(
          color: AppColors.surfaceHigh,
          child: Center(
            child: Icon(Icons.movie_outlined,
                size: 32, color: AppColors.textMuted),
          ),
        );
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.cardEdge),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: url.isEmpty
              ? placeholder()
              : CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  memCacheWidth: 480,
                  memCacheHeight: 720,
                  maxWidthDiskCache: 480,
                  maxHeightDiskCache: 720,
                  cacheManager: AppCacheManager.instance,
                  fadeInDuration: AppTheme.durationFast,
                  placeholder: (_, __) => placeholder(),
                  errorWidget: (_, __, ___) => placeholder(),
                ),
        ),
      ),
    );
  }
}

class _Plot extends StatelessWidget {
  const _Plot({required this.infoAsync, required this.maxLines});

  final AsyncValue<VodInfo?> infoAsync;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final info = infoAsync.valueOrNull;
    final String text;
    final bool quiet;
    if (info != null && info.plot.isNotEmpty) {
      text = info.plot;
      quiet = false;
    } else if (infoAsync.isLoading) {
      text = 'Lecture de la fiche…';
      quiet = true;
    } else {
      text = 'Le fournisseur ne donne pas de résumé pour ce film.';
      quiet = true;
    }
    return ConstrainedBox(
      // A readable measure, even on a wide TV.
      constraints: const BoxConstraints(maxWidth: 620),
      child: Text(
        text,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        style: AppTheme.body(
          fontSize: 15,
          height: 1.45,
          color: quiet ? AppColors.textMuted : AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _Credit extends StatelessWidget {
  const _Credit({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label  ',
              style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
            ),
            TextSpan(text: value),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTheme.body(fontSize: 14, color: AppColors.textSecondary),
      ),
    );
  }
}
