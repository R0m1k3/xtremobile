import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/epg_programme.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/widgets/action_pill.dart';
import 'package:xtremobile/features/iptv/widgets/player_osd.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';

/// « Replay » of a channel that has catch-up: the days the provider keeps,
/// then the programmes it recorded that day, latest first. Picking one plays
/// it; [replace] swaps the current screen (the live player) for the replay.
Future<void> openReplay(
  BuildContext context,
  PlaylistConfig playlist,
  model.Channel channel, {
  bool replace = false,
}) async {
  final programme = await pickReplay(context, playlist, channel);
  if (programme == null || !context.mounted) return;
  await playReplay(context, playlist, channel, programme, replace: replace);
}

/// The sheet of [openReplay] alone: the programme picked, null if closed.
Future<EpgProgramme?> pickReplay(
  BuildContext context,
  PlaylistConfig playlist,
  model.Channel channel,
) {
  final size = MediaQuery.sizeOf(context);
  return showAppSheet<EpgProgramme>(
    context,
    title: 'Replay',
    isScrollControlled: true,
    builder: (_) => ReplayPicker(
      playlist: playlist,
      channel: channel,
      listHeight: (size.height * .55).clamp(220.0, 460.0),
    ),
  );
}

/// Plays [programme] of [channel] from its recording, like a film.
Future<void> playReplay(
  BuildContext context,
  PlaylistConfig playlist,
  model.Channel channel,
  EpgProgramme programme, {
  bool replace = false,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final service =
      await container.read(mobileXtreamServiceProvider(playlist).future);
  final url = service.getReplayUrl(channel.streamId, programme);
  if (url == null || !context.mounted) return;
  final route = MaterialPageRoute<void>(
    builder: (_) => NativePlayerScreen(
      streamId: channel.streamId,
      title: programme.title.isEmpty
          ? channel.name
          : '${programme.title} · ${channel.name}',
      playlist: playlist,
      streamType: model.StreamType.vod,
      replayUrl: url,
    ),
  );
  final navigator = Navigator.of(context);
  if (replace) {
    await navigator.pushReplacement(route);
  } else {
    await navigator.push(route);
  }
}

class ReplayPicker extends ConsumerStatefulWidget {
  const ReplayPicker({
    super.key,
    required this.playlist,
    required this.channel,
    required this.listHeight,
  });

  final PlaylistConfig playlist;
  final model.Channel channel;
  final double listHeight;

  @override
  ConsumerState<ReplayPicker> createState() => _ReplayPickerState();
}

class _ReplayPickerState extends ConsumerState<ReplayPicker> {
  late Future<List<EpgProgramme>> _guide = _load();
  DateTime? _day;

  Future<List<EpgProgramme>> _load() async {
    final service =
        await ref.read(mobileXtreamServiceProvider(widget.playlist).future);
    return service.getEpgTable(widget.channel.streamId);
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.channel.archiveDays;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${widget.channel.name} · $days jour${days > 1 ? 's' : ''} gardé'
          '${days > 1 ? 's' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.body(fontSize: 15, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: widget.listHeight,
          child: FutureBuilder<List<EpgProgramme>>(
            future: _guide,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(minHeight: 2),
                );
              }
              if (snapshot.hasError) {
                return _Notice(
                  text: 'Le guide du replay ne répond pas.',
                  action: AppDialogButton(
                    label: 'Réessayer',
                    autofocus: true,
                    onPressed: () => setState(() => _guide = _load()),
                  ),
                );
              }
              final now = DateTime.now();
              final days = replayDays(snapshot.data ?? const [], now);
              if (days.isEmpty) {
                return _Notice(
                  text: 'Aucun programme à revoir sur cette chaîne pour '
                      'l’instant : le fournisseur ne donne pas encore son '
                      'guide des jours passés.',
                  action: AppDialogButton(
                    label: 'Fermer',
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                );
              }
              final selected = days.firstWhere(
                (d) => d.day == _day,
                orElse: () => days.first,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    child: Row(
                      children: [
                        for (final d in days)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: ActionPill(
                              icon: Icons.calendar_today_rounded,
                              label: replayDayLabel(d.day, now),
                              active: d == selected,
                              onPressed: () => setState(() => _day = d.day),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: ListView.separated(
                      key: PageStorageKey('replay-${selected.day}'),
                      itemCount: selected.programmes.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final p = selected.programmes[i];
                        return AppDialogTile(
                          icon: Icons.play_arrow_rounded,
                          label: p.title.isEmpty ? 'Sans titre' : p.title,
                          value: programmeTimes(p),
                          autofocus: i == 0,
                          onPressed: () => Navigator.of(context).pop(p),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// « 20:55 – 22:30 · 1 h 35 ».
String programmeTimes(EpgProgramme p) {
  final minutes = p.length.inMinutes;
  final length = minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} h'
          '${minutes % 60 == 0 ? '' : ' ${(minutes % 60).toString().padLeft(2, '0')}'}';
  return '${formatClock(p.start)} – ${formatClock(p.end)} · $length';
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: AppTheme.body(
            fontSize: 15,
            height: 1.45,
            color: AppColors.textMuted,
          ),
        ),
        if (action != null) ...[const SizedBox(height: 14), action!],
      ],
    );
  }
}
