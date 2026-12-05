import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/epg_programme.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/theme/glass.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';
import 'package:xtremobile/features/iptv/widgets/action_pill.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';
import 'package:xtremobile/features/iptv/widgets/player_osd.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';
import 'package:xtremobile/mobile/widgets/tv_focusable.dart';

/// Which part of the day the guide shows. A fixed window that fits the
/// screen: nothing scrolls sideways, the remote only goes up and down the
/// channels and along one row.
enum GuideWindow { earlier, now, tonight }

/// Start and end of [window] at [now]; [span] is what fits the screen.
({DateTime start, DateTime end}) guideRange(
  GuideWindow window,
  DateTime now,
  Duration span,
) {
  final half = DateTime(
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute < 30 ? 0 : 30,
  );
  switch (window) {
    case GuideWindow.now:
      return (start: half, end: half.add(span));
    case GuideWindow.earlier:
      final end = half.add(const Duration(minutes: 30));
      return (start: end.subtract(span), end: end);
    case GuideWindow.tonight:
      final start = DateTime(now.year, now.month, now.day, 20, 30);
      return (start: start, end: start.add(span));
  }
}

/// The programmes of [list] that show between [start] and [end].
List<EpgProgramme> programmesBetween(
  List<EpgProgramme> list,
  DateTime start,
  DateTime end,
) =>
    [
      for (final p in list)
        if (p.end.isAfter(start) && p.start.isBefore(end)) p,
    ];

/// « Guide TV »: the favourite channels, one row each, on a timeline of a
/// few hours (now, tonight, or earlier for catch-up). A programme opens its
/// sheet: watch the channel, or watch it again when the provider recorded it.
class MobileGuideScreen extends ConsumerStatefulWidget {
  const MobileGuideScreen({super.key, required this.playlist});

  final PlaylistConfig playlist;

  /// Rows shown at most: the guide asks the provider once per channel.
  static const int maxChannels = 60;

  @override
  ConsumerState<MobileGuideScreen> createState() => _MobileGuideScreenState();
}

class _MobileGuideScreenState extends ConsumerState<MobileGuideScreen> {
  List<model.Channel>? _channels;
  bool _failed = false;
  GuideWindow _window = GuideWindow.now;
  DateTime _now = DateTime.now();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    // The « now » line moves with the clock.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<XtreamServiceMobile> get _service =>
      ref.read(mobileXtreamServiceProvider(widget.playlist).future);

  Future<void> _load() async {
    try {
      final favorites = ref.read(mobileFavoritesProvider);
      final service = await _service;
      final index = favorites.isEmpty ? null : await service.channelIndex();
      final channels = [
        if (index != null)
          for (final c in index.items)
            if (favorites.contains(c.streamId)) c,
      ].take(MobileGuideScreen.maxChannels).toList();
      if (mounted) setState(() => _channels = channels);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  bool get _anyArchive => _channels?.any((c) => c.archiveDays > 0) ?? false;

  void _watch(int index) {
    final channels = _channels!;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: channels[index].streamId,
          title: channels[index].name,
          playlist: widget.playlist,
          streamType: model.StreamType.live,
          // ▲▼ in the player goes through the favourites, as in the guide.
          channels: channels,
          initialIndex: index,
        ),
      ),
    );
  }

  Future<void> _replay(model.Channel channel, EpgProgramme programme) async {
    final service = await _service;
    final url = service.getReplayUrl(channel.streamId, programme);
    if (url == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: channel.streamId,
          title: programme.title.isEmpty ? channel.name : programme.title,
          playlist: widget.playlist,
          streamType: model.StreamType.vod,
          replayUrl: url,
        ),
      ),
    );
  }

  Future<void> _openProgramme(int index, EpgProgramme programme) async {
    final channel = _channels![index];
    final now = DateTime.now();
    final past = !programme.end.isAfter(now);
    final canReplay = past &&
        programme.hasArchive &&
        channel.archiveDays > 0 &&
        programme.archiveStart.isNotEmpty;
    final when = '${formatClock(programme.start)} – '
        '${formatClock(programme.end)} · ${channel.name}';

    await showAppSheet<void>(
      context,
      title: programme.title.isEmpty ? channel.name : programme.title,
      builder: (sheetContext) {
        void run(VoidCallback action) {
          Navigator.pop(sheetContext);
          action();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              when,
              style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
            ),
            if (programme.description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                programme.description,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.body(
                  fontSize: 15,
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (canReplay) ...[
              AppDialogTile(
                icon: Icons.replay_rounded,
                label: 'Revoir',
                value: 'depuis le début',
                autofocus: true,
                onPressed: () => run(() => _replay(channel, programme)),
              ),
              const SizedBox(height: 8),
            ],
            AppDialogTile(
              icon: Icons.live_tv_rounded,
              label:
                  past ? 'Regarder la chaîne en direct' : 'Regarder la chaîne',
              autofocus: !canReplay,
              onPressed: () => run(() => _watch(index)),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = FormFactors.of(context);
    final tv = form == FormFactor.tv;
    final side = tv ? 48.0 : 16.0;
    final span = Duration(hours: form == FormFactor.phone ? 2 : 3);
    final range = guideRange(_window, _now, span);
    final labelWidth = switch (form) {
      FormFactor.tv => 200.0,
      FormFactor.tablet => 180.0,
      FormFactor.phone => 64.0,
    };
    final rowHeight = tv ? 64.0 : 60.0;

    final windows = [
      if (_anyArchive) (GuideWindow.earlier, 'Plus tôt', Icons.history_rounded),
      (GuideWindow.now, 'Maintenant', Icons.schedule_rounded),
      (GuideWindow.tonight, 'Ce soir', Icons.nightlight_outlined),
    ];

    final header = Padding(
      padding: EdgeInsets.fromLTRB(side, tv ? 32 : 8, side, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tv)
            Text(
              '‹ Direct',
              style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
            )
          else
            IconButton(
              tooltip: 'Retour',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back),
              color: AppColors.textPrimary,
            ),
          Text('Guide TV', style: AppTheme.display(fontSize: tv ? 28 : 30)),
          const SizedBox(height: 14),
          // One line, scrolled on a narrow phone rather than wrapped.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final (window, label, icon) in windows) ...[
                  if (window != windows.first.$1) const SizedBox(width: 10),
                  ActionPill(
                    icon: icon,
                    label: label,
                    active: _window == window,
                    onPressed: () => setState(() {
                      _now = DateTime.now();
                      _window = window;
                    }),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final channels = _channels;
    final Widget body;
    if (channels == null && !_failed) {
      body = const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    } else if (_failed || channels!.isEmpty) {
      body = _Message(
        _failed
            ? 'Liste des chaînes indisponible, réessayez dans un instant.'
            : 'Aucune chaîne favorite pour l\'instant.\n'
                'Dans Direct, ${tv ? 'maintiens OK' : 'appuie longuement'} '
                'sur une chaîne pour l\'ajouter : elle apparaîtra ici avec '
                'ses programmes.',
      );
    } else {
      body = Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: side),
            child: _Ruler(
              start: range.start,
              end: range.end,
              now: _now,
              labelWidth: labelWidth,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(side, 0, side, 32),
              itemCount: channels.length,
              itemExtent: rowHeight + 8,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _GuideRow(
                  key: ValueKey(channels[i].streamId),
                  channel: channels[i],
                  service: _service,
                  start: range.start,
                  end: range.end,
                  now: _now,
                  labelWidth: labelWidth,
                  compact: form == FormFactor.phone,
                  autofocus: tv && i == 0,
                  onChannel: () => _watch(i),
                  onProgramme: (p) => _openProgramme(i, p),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AmbientBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [header, Expanded(child: body)],
          ),
        ),
      ),
    );
  }
}

/// Half-hour marks above the rows, and the « now » mark.
class _Ruler extends StatelessWidget {
  const _Ruler({
    required this.start,
    required this.end,
    required this.now,
    required this.labelWidth,
  });

  final DateTime start;
  final DateTime end;
  final DateTime now;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final minutes = end.difference(start).inMinutes;
    return SizedBox(
      height: 22,
      child: Row(
        children: [
          SizedBox(width: labelWidth + 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final perMinute = box.maxWidth / minutes;
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    for (var m = 0; m < minutes; m += 30)
                      Positioned(
                        left: m * perMinute,
                        top: 0,
                        child: Text(
                          formatClock(start.add(Duration(minutes: m))),
                          style: AppTheme.body(
                            fontSize: 13,
                            color: AppColors.textMuted,
                            fontFeatures: AppTheme.tabular,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideRow extends StatefulWidget {
  const _GuideRow({
    super.key,
    required this.channel,
    required this.service,
    required this.start,
    required this.end,
    required this.now,
    required this.labelWidth,
    required this.compact,
    required this.autofocus,
    required this.onChannel,
    required this.onProgramme,
  });

  final model.Channel channel;
  final Future<XtreamServiceMobile> service;
  final DateTime start;
  final DateTime end;
  final DateTime now;
  final double labelWidth;

  /// Phone: the logo alone stands for the channel.
  final bool compact;
  final bool autofocus;
  final VoidCallback onChannel;
  final ValueChanged<EpgProgramme> onProgramme;

  @override
  State<_GuideRow> createState() => _GuideRowState();
}

class _GuideRowState extends State<_GuideRow> {
  List<EpgProgramme>? _programmes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final service = await widget.service;
      final list = await service.getEpgTable(widget.channel.streamId);
      if (mounted) setState(() => _programmes = list);
    } catch (_) {
      if (mounted) setState(() => _programmes = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final label = TVFocusable(
      autofocus: widget.autofocus,
      paintsOwnFocus: true,
      borderRadius: BorderRadius.circular(10),
      onPressed: widget.onChannel,
      child: Builder(
        builder: (context) {
          final lit = TVFocusable.isFocused(context);
          return Container(
            width: widget.labelWidth,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: lit ? AppColors.focus : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                ChannelLogo(
                  url: channel.streamIcon,
                  name: channel.name,
                  width: 48,
                  height: 34,
                  inset: true,
                ),
                if (!widget.compact) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.body(
                        fontSize: 14,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: lit ? AppColors.onFocus : AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label,
        const SizedBox(width: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => _timeline(box.maxWidth),
          ),
        ),
      ],
    );
  }

  Widget _timeline(double width) {
    final programmes = _programmes;
    final start = widget.start;
    final minutes = widget.end.difference(start).inMinutes;
    final perMinute = width / minutes;
    double x(DateTime t) =>
        (t.difference(start).inSeconds / 60 * perMinute).clamp(0.0, width);

    final shown = programmes == null
        ? const <EpgProgramme>[]
        : programmesBetween(programmes, start, widget.end);
    final nowX = widget.now.isAfter(start) && widget.now.isBefore(widget.end)
        ? x(widget.now)
        : null;

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        if (programmes == null)
          const Positioned.fill(child: _Placeholder(text: ''))
        else if (shown.isEmpty)
          const Positioned.fill(
            child: _Placeholder(text: 'Pas de programme annoncé'),
          ),
        for (final p in shown)
          Positioned(
            left: x(p.start),
            width: (x(p.end) - x(p.start) - 3).clamp(0.0, width),
            top: 0,
            bottom: 0,
            child: _ProgrammeCell(
              programme: p,
              now: widget.now,
              replayable: p.hasArchive && widget.channel.archiveDays > 0,
              onPressed: () => widget.onProgramme(p),
            ),
          ),
        if (nowX != null)
          Positioned(
            left: nowX - 1,
            width: 2,
            top: 0,
            bottom: 0,
            child: const IgnorePointer(
              child: ColoredBox(color: AppColors.live),
            ),
          ),
      ],
    );
  }
}

class _ProgrammeCell extends StatelessWidget {
  const _ProgrammeCell({
    required this.programme,
    required this.now,
    required this.replayable,
    required this.onPressed,
  });

  final EpgProgramme programme;
  final DateTime now;
  final bool replayable;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final onAir = programme.isOnAt(now);
    final past = !programme.end.isAfter(now);
    return TVFocusable(
      paintsOwnFocus: true,
      scale: 1.0,
      borderRadius: BorderRadius.circular(8),
      onPressed: onPressed,
      child: Builder(
        builder: (context) {
          final lit = TVFocusable.isFocused(context);
          final ink = lit
              ? AppColors.onFocus
              : past
                  ? AppColors.textMuted
                  : AppColors.textPrimary;
          return LayoutBuilder(
            builder: (context, box) => Container(
              padding: EdgeInsets.symmetric(
                horizontal: box.maxWidth < 40 ? 0 : 10,
              ),
              decoration: BoxDecoration(
                color: lit
                    ? AppColors.focus
                    : onAir
                        ? AppColors.surfaceHigh
                        : AppColors.surface,
                borderRadius: BorderRadius.circular(8),
              ),
              child: box.maxWidth < 40
                  ? const SizedBox.shrink()
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          programme.title.isEmpty ? '—' : programme.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.body(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (replayable && past) ...[
                              Icon(
                                Icons.replay_rounded,
                                size: 13,
                                color: lit
                                    ? AppColors.onFocusMuted
                                    : AppColors.accent,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                formatClock(programme.start),
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: AppTheme.body(
                                  fontSize: 12,
                                  color: lit
                                      ? AppColors.onFocusMuted
                                      : AppColors.textMuted,
                                  fontFeatures: AppTheme.tabular,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: AppTheme.body(fontSize: 13, color: AppColors.textMuted),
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
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppTheme.body(
              fontSize: 15,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
