import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import 'package:xtremobile/core/database/hive_service.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/services/backup_service.dart';
import 'package:xtremobile/core/services/transfer_server.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/theme/glass.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/features/iptv/widgets/action_pill.dart';
import 'package:xtremobile/mobile/providers/library_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';

/// Sends this device's favourites, lists and settings to another device on
/// the same Wi-Fi, or receives them. Both ends show a QR code for a phone's
/// browser: download the backup as a file, or upload a saved one.
class BackupTransferScreen extends ConsumerStatefulWidget {
  const BackupTransferScreen({super.key, required this.sending});

  final bool sending;

  /// The page stops by itself after this long.
  static const Duration lifetime = Duration(minutes: 10);

  @override
  ConsumerState<BackupTransferScreen> createState() =>
      _BackupTransferScreenState();
}

enum _Phase { starting, ready, offline, stopped, failed }

class _BackupTransferScreenState extends ConsumerState<BackupTransferScreen> {
  TransferServer? _server;
  _Phase _phase = _Phase.starting;
  Timer? _stopTimer;

  /// Sending: the address of the last device that took the backup.
  String? _sentTo;

  /// Receiving: what happened last (« Réception… », the result).
  String? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _stopTimer?.cancel();
    _server?.stop();
    super.dispose();
  }

  List<PlaylistConfig> get _playlists {
    try {
      return HiveService.playlistsBox.values.toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _start() async {
    String? backup;
    if (widget.sending) {
      try {
        backup = jsonEncode(await BackupService.build(_playlists));
      } catch (_) {
        if (mounted) setState(() => _phase = _Phase.failed);
        return;
      }
    }
    final server = await TransferServer.start(
      backup: backup == null ? null : () => backup!,
      onSent: (from) {
        if (mounted) setState(() => _sentTo = from);
      },
      onUpload: widget.sending ? null : _onUpload,
    );
    if (!mounted) {
      await server?.stop();
      return;
    }
    setState(() {
      _server = server;
      _phase = server == null ? _Phase.offline : _Phase.ready;
    });
    _stopTimer = Timer(BackupTransferScreen.lifetime, () {
      _server?.stop();
      if (mounted) setState(() => _phase = _Phase.stopped);
    });
  }

  /// A file sent from a phone's browser.
  Future<String?> _onUpload(String text) async {
    final data = BackupService.parse(text);
    if (data == null) {
      return 'Ce fichier n\'est pas une sauvegarde XtremFlow.';
    }
    if (_busy) return 'Une sauvegarde est déjà en cours de reprise.';
    unawaited(_confirmAndApply(data));
    return null;
  }

  /// Another XtremFlow sending on the same Wi-Fi: its number is enough.
  Future<void> _fetchFromDevice() async {
    final server = _server;
    final prefix = server == null ? '' : TransferServer.prefixOf(server.host);
    final typed = await showAppTextInput(
      context,
      title: 'Numéro affiché sur l\'autre appareil',
      hint: prefix.isEmpty ? '192.168.1.34 4829' : 'par exemple 34 4829',
      keyboardType: TextInputType.number,
      confirmLabel: 'Recevoir',
    );
    final value = typed?.trim() ?? '';
    if (value.isEmpty || !mounted) return;
    final target = TransferServer.target(value, server?.host ?? '');
    if (target == null) {
      setState(() => _status = '« $value » n\'est pas un numéro d\'appareil.');
      return;
    }
    final host = target.host;
    setState(() {
      _busy = true;
      _status = 'Réception depuis $host…';
    });
    Map<String, dynamic>? data;
    try {
      data = BackupService.parse(
        await TransferServer.fetch(
          host,
          port: target.port,
          key: target.key,
        ),
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (data == null) {
      setState(
        () => _status = 'Rien reçu de $host. Vérifie que l\'autre appareil '
            'affiche bien « Envoyer », que le numéro est complet et qu\'il est '
            'sur le même Wi-Fi.',
      );
      return;
    }
    await _confirmAndApply(data);
  }

  Future<void> _confirmAndApply(Map<String, dynamic> data) async {
    if (!mounted) return;
    _busy = true;
    final summary = BackupService.summarize(data);
    final ok = await showAppConfirm(
      context,
      title: 'Reprendre cette sauvegarde ?',
      message: '${_capitalized(summary.describe())}.\n'
          'Les favoris et les listes s\'ajoutent à ceux de cet appareil, '
          'les réglages sont remplacés.',
      confirmLabel: 'Reprendre',
    );
    if (!ok || !mounted) {
      _busy = false;
      if (mounted) setState(() => _status = 'Sauvegarde non reprise.');
      return;
    }
    try {
      final done = await BackupService.apply(data, _playlists);
      // The providers read their boxes again.
      ref
        ..invalidate(mobileSettingsProvider)
        ..invalidate(mobileWatchHistoryProvider)
        ..invalidate(mobileFavoritesProvider)
        ..invalidate(mobileFavoriteCategoriesProvider)
        ..invalidate(libraryProvider);
      if (!mounted) return;
      setState(() {
        _status = 'C\'est fait : ${done.describe()}.'
            '${done.skipped > 0 ? ' ${done.skipped} élément'
                '${done.skipped > 1 ? 's' : ''} d\'une liste IPTV absente '
                'de cet appareil ${done.skipped > 1 ? 'ont' : 'a'} été '
                'laissé${done.skipped > 1 ? 's' : ''} de côté.' : ''}';
      });
    } catch (_) {
      if (mounted)
        setState(() => _status = 'La sauvegarde n\'a pas pu être reprise.');
    } finally {
      _busy = false;
    }
  }

  static String _capitalized(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  @override
  Widget build(BuildContext context) {
    final form = FormFactors.of(context);
    final tv = form == FormFactor.tv;
    final wide = form != FormFactor.phone;
    final server = _server;

    final title = widget.sending
        ? 'Envoyer vers un autre appareil'
        : 'Recevoir une sauvegarde';

    final Widget info;
    if (_phase == _Phase.starting) {
      info = const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    } else if (_phase == _Phase.failed) {
      info = _Paragraph(
        'La sauvegarde de cet appareil n\'a pas pu être préparée.',
      );
    } else if (_phase == _Phase.offline || server == null) {
      info = _Paragraph(
        'Pas de réseau local : connecte cet appareil au même Wi-Fi que '
        'l\'autre, puis rouvre cet écran.',
      );
    } else {
      info = widget.sending ? _sendInfo(server, tv) : _receiveInfo(tv);
    }

    final qr = server == null || _phase != _Phase.ready
        ? null
        : _QrCard(
            data: server.url,
            caption: widget.sending
                ? 'Avec un téléphone : scanne pour garder le fichier'
                : 'Avec un téléphone : scanne pour envoyer un fichier',
            size: tv ? 200 : 220,
          );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AmbientBackground(
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tv ? 48 : 20,
              tv ? 32 : 8,
              tv ? 48 : 20,
              tv ? 32 : 20,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tv)
                  Text(
                    '‹ Réglages',
                    style: AppTheme.body(
                      fontSize: 14,
                      color: AppColors.textMuted,
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Retour',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.arrow_back),
                    color: AppColors.textPrimary,
                  ),
                Text(title, style: AppTheme.display(fontSize: tv ? 28 : 28)),
                SizedBox(height: tv ? 24 : 20),
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: info),
                            if (qr != null) ...[
                              const SizedBox(width: 40),
                              qr,
                            ],
                          ],
                        )
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              info,
                              if (qr != null) ...[
                                const SizedBox(height: 28),
                                Center(child: qr),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sendInfo(TransferServer server, bool tv) {
    final stopped = _phase == _Phase.stopped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Paragraph(
          'Sur l\'autre appareil : Réglages, « Recevoir une sauvegarde », '
          'puis saisis ce numéro.',
        ),
        const SizedBox(height: 8),
        Text(
          server.code,
          style: AppTheme.display(fontSize: tv ? 72 : 64)
              .copyWith(fontFeatures: AppTheme.tabular),
        ),
        Text(
          server.url,
          style: AppTheme.body(fontSize: 14, color: AppColors.textMuted),
        ),
        const SizedBox(height: 16),
        _Paragraph(
          stopped
              ? 'Envoi arrêté. Rouvre cet écran pour recommencer.'
              : _sentTo != null
                  ? 'Envoyé${_sentTo!.isEmpty ? '' : ' à $_sentTo'}.'
                  : 'Favoris, listes, reprises et réglages, sans les mots de '
                      'passe. L\'envoi s\'arrête quand tu quittes cet écran.',
          color: _sentTo != null ? AppColors.accent : AppColors.textSecondary,
        ),
        const SizedBox(height: 20),
        ActionPill(
          icon: Icons.check_rounded,
          label: 'Terminé',
          primary: true,
          autofocus: true,
          onPressed: () => Navigator.maybePop(context),
        ),
      ],
    );
  }

  Widget _receiveInfo(bool tv) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Paragraph(
          'Depuis un autre appareil XtremFlow : choisis « Envoyer vers un '
          'autre appareil », puis saisis ici le numéro qu\'il affiche.',
        ),
        const SizedBox(height: 16),
        ActionPill(
          icon: Icons.dialpad_rounded,
          label: 'Saisir le numéro',
          primary: true,
          autofocus: true,
          onPressed: _busy ? () {} : _fetchFromDevice,
        ),
        const SizedBox(height: 20),
        _Paragraph(
          _phase == _Phase.stopped
              ? 'Réception arrêtée. Rouvre cet écran pour recommencer.'
              : 'Depuis un téléphone : scanne le code, puis choisis un '
                  'fichier de sauvegarde.',
        ),
        if (_status != null) ...[
          const SizedBox(height: 16),
          _Paragraph(_status!, color: AppColors.textPrimary),
        ],
      ],
    );
  }
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(this.text, {this.color = AppColors.textSecondary});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Text(
        text,
        style: AppTheme.body(fontSize: 16, height: 1.45, color: color),
      ),
    );
  }
}

/// The page's address as a QR code, dark on white (cameras need contrast).
class _QrCard extends StatelessWidget {
  const _QrCard({
    required this.data,
    required this.caption,
    required this.size,
  });

  final String data;
  final String caption;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    return SizedBox(
      width: size,
      child: Column(
        children: [
          Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: CustomPaint(painter: _QrPainter(image)),
          ),
          const SizedBox(height: 10),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: AppTheme.body(fontSize: 13, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.shortestSide / count;
    final paint = Paint()..color = const Color(0xFF111112);
    for (var r = 0; r < count; r++) {
      for (var c = 0; c < count; c++) {
        if (image.isDark(r, c)) {
          // A hair wider than the cell: no seams between modules.
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.5, cell + 0.5),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => false;
}
