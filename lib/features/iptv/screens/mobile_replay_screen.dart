import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/theme/glass.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/utils/group_label.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/widgets/replay_picker.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';

/// One group of channels that keep their programmes.
class ReplayGroup {
  const ReplayGroup({required this.name, required this.channels});

  final String name;
  final List<model.Channel> channels;
}

/// The channels of [channels] with catch-up, by group: the groups in the
/// order of the Direct tab (France first), the channels in the provider's
/// order. Groups without any replay channel are left out.
List<ReplayGroup> replayGroups(
  List<model.Category> categories,
  Iterable<model.Channel> channels,
) {
  final byGroup = <String, List<model.Channel>>{};
  for (final c in channels) {
    if (c.archiveDays > 0) byGroup.putIfAbsent(c.categoryId, () => []).add(c);
  }
  final names = {for (final c in categories) c.categoryId: c.categoryName};
  final groups = [
    for (final entry in byGroup.entries)
      ReplayGroup(
        name: names[entry.key] ?? 'Autres chaînes',
        channels: entry.value,
      ),
  ];
  return GroupLabel.homeFirst(groups, (g) => g.name);
}

/// « Replay » (Direct): every channel whose programmes the provider keeps,
/// group by group; a channel opens its days and programmes.
class MobileReplayScreen extends ConsumerStatefulWidget {
  const MobileReplayScreen({super.key, required this.playlist});

  final PlaylistConfig playlist;

  @override
  ConsumerState<MobileReplayScreen> createState() => _MobileReplayScreenState();
}

class _MobileReplayScreenState extends ConsumerState<MobileReplayScreen> {
  late Future<List<ReplayGroup>> _groups = _load();
  ReplayGroup? _open;

  Future<List<ReplayGroup>> _load() async {
    final service =
        await ref.read(mobileXtreamServiceProvider(widget.playlist).future);
    final categories = await service.getLiveCategories();
    final index = await service.channelIndex();
    return replayGroups(categories, index.items);
  }

  @override
  Widget build(BuildContext context) {
    final tv = FormFactors.of(context) == FormFactor.tv;
    final side = tv ? 48.0 : 16.0;
    final open = _open;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(side, tv ? 32 : 8, side, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tv)
            Text(
              open == null ? '‹ Direct' : '‹ Replay',
              style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
            )
          else
            IconButton(
              tooltip: 'Retour',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back),
              color: AppColors.textPrimary,
            ),
          Text(
            open == null ? 'Replay' : GroupLabel.parse(open.name).name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.display(fontSize: tv ? 28 : 30),
          ),
        ],
      ),
    );

    final body = FutureBuilder<List<ReplayGroup>>(
      future: _groups,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(strokeWidth: 2.5),
          );
        }
        if (snapshot.hasError) {
          return _Notice(
            text: 'Liste des chaînes indisponible.',
            action: AppDialogButton(
              label: 'Réessayer',
              autofocus: true,
              onPressed: () => setState(() => _groups = _load()),
            ),
          );
        }
        final groups = snapshot.data ?? const <ReplayGroup>[];
        if (groups.isEmpty) {
          return const _Notice(
            text: 'Ton fournisseur ne garde les programmes d’aucune chaîne : '
                'pas de replay avec cet abonnement.',
          );
        }
        final count = groups.fold<int>(0, (n, g) => n + g.channels.length);
        final tiles = open == null
            ? [
                for (final (i, g) in groups.indexed)
                  AppDialogTile(
                    key: ValueKey('g-${g.name}'),
                    icon: Icons.folder_outlined,
                    label: g.name,
                    value: '${g.channels.length} '
                        'chaîne${g.channels.length > 1 ? 's' : ''}',
                    trailing: Icons.chevron_right_rounded,
                    autofocus: i == 0,
                    onPressed: () => setState(() => _open = g),
                  ),
              ]
            : [
                for (final (i, c) in open.channels.indexed)
                  AppDialogTile(
                    key: ValueKey('c-${c.streamId}'),
                    icon: Icons.history_rounded,
                    label: GroupLabel.plain(c.name),
                    value: '${c.archiveDays} '
                        'jour${c.archiveDays > 1 ? 's' : ''}',
                    autofocus: i == 0,
                    onPressed: () =>
                        openReplay(context, widget.playlist, c),
                  ),
              ];
        return Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.separated(
              key: PageStorageKey(open?.name ?? 'groups'),
              padding: EdgeInsets.fromLTRB(side, 0, side, 32),
              itemCount: tiles.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) => i == 0
                  ? Text(
                      open == null
                          ? '$count chaînes gardent leurs programmes. '
                              'Les autres n’ont pas de replay chez ton '
                              'fournisseur.'
                          : 'Choisis une chaîne, puis le jour et le '
                              'programme.',
                      style: AppTheme.body(
                        fontSize: 14,
                        height: 1.4,
                        color: AppColors.textMuted,
                      ),
                    )
                  : tiles[i - 1],
            ),
          ),
        );
      },
    );

    return PopScope(
      // Back from a group comes back to the groups, not to Direct.
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _open != null) setState(() => _open = null);
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AmbientBackground(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, Expanded(child: body)],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                textAlign: TextAlign.center,
                style: AppTheme.body(
                  fontSize: 15,
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
              if (action != null) ...[const SizedBox(height: 14), action!],
            ],
          ),
        ),
      ),
    );
  }
}
