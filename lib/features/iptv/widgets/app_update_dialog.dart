import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:xtremobile/core/services/app_update_service.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(),
);

/// The newer release, or null when the app is up to date (or offline).
/// Asked once per launch; Réglages → Mise à jour asks again.
final appUpdateProvider = FutureProvider<AppUpdate?>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return ref.watch(appUpdateServiceProvider).check(info.version);
});

const String _settingsBox = 'mobile_settings';
const String _laterKey = 'updateLaterVersion';

/// Shows the update at launch, unless « Plus tard » was already answered for
/// this very version (it stays available in Réglages).
Future<void> offerUpdateAtLaunch(BuildContext context, WidgetRef ref) async {
  final update = await ref.read(appUpdateProvider.future);
  if (update == null || !AppUpdateService.canInstallHere) return;
  final box = await Hive.openBox(_settingsBox);
  if (box.get(_laterKey) == update.version) return;
  if (!context.mounted) return;
  final installing = await showAppUpdateDialog(context, ref, update);
  if (!installing) await box.put(_laterKey, update.version);
}

/// True when the installer was started.
Future<bool> showAppUpdateDialog(
  BuildContext context,
  WidgetRef ref,
  AppUpdate update,
) async {
  final started = await showAppDialog<bool>(
    context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(
      update: update,
      service: ref.read(appUpdateServiceProvider),
    ),
  );
  return started ?? false;
}

enum _Step { offer, downloading, permission, failed }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.update, required this.service});

  final AppUpdate update;
  final AppUpdateService service;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  _Step _step = _Step.offer;
  double _progress = 0;
  File? _apk;
  bool _noSettingsScreen = false;
  final CancelToken _cancel = CancelToken();

  @override
  void dispose() {
    if (!_cancel.isCancelled) _cancel.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    setState(() {
      _step = _Step.downloading;
      _progress = 0;
    });
    try {
      var shown = 0;
      final apk = await widget.service.download(
        widget.update,
        cancelToken: _cancel,
        onProgress: (p) {
          // One repaint per percent is plenty on a TV.
          final percent = (p * 100).floor();
          if (percent == shown || !mounted) return;
          shown = percent;
          setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      _apk = apk;
      await _install();
    } catch (_) {
      if (mounted && !_cancel.isCancelled) {
        setState(() => _step = _Step.failed);
      }
    }
  }

  Future<void> _install() async {
    final apk = _apk;
    if (apk == null) return;
    if (!await widget.service.canInstall()) {
      if (mounted) setState(() => _step = _Step.permission);
      return;
    }
    try {
      await widget.service.install(apk);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _step = _Step.failed);
    }
  }

  Future<void> _openSettings() async {
    final opened = await widget.service.openInstallSettings();
    if (mounted && !opened) setState(() => _noSettingsScreen = true);
  }

  @override
  Widget build(BuildContext context) {
    final version = widget.update.version;
    void close() => Navigator.of(context).pop(false);

    switch (_step) {
      case _Step.offer:
        return AppDialog(
          title: 'Version $version disponible',
          message: 'Téléchargement de ${widget.update.sizeLabel}, puis '
              'l\'appareil demande de confirmer l\'installation. '
              'Les réglages et les favoris sont conservés.',
          actions: [
            AppDialogButton(label: 'Plus tard', onPressed: close),
            AppDialogButton(
              label: 'Installer',
              primary: true,
              autofocus: true,
              onPressed: _download,
            ),
          ],
        );
      case _Step.downloading:
        return AppDialog(
          title: 'Téléchargement de la version $version',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: _progress, minHeight: 6),
              ),
              const SizedBox(height: 10),
              Text(
                '${(_progress * 100).floor()} %',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
          actions: [
            AppDialogButton(
              label: 'Annuler',
              autofocus: true,
              onPressed: close,
            ),
          ],
        );
      case _Step.permission:
        return AppDialog(
          title: 'Autoriser l\'installation',
          message: _noSettingsScreen
              ? 'Sur Fire TV : Paramètres → Ma Fire TV → Options pour les '
                  'développeurs → Installer des applications inconnues → '
                  'XtremFlow : activé. Reviens ensuite ici et appuie sur '
                  'Réessayer.'
              : 'L\'appareil doit autoriser XtremFlow à installer sa mise à '
                  'jour. Active l\'autorisation, reviens ici, puis appuie sur '
                  'Réessayer.',
          actions: [
            AppDialogButton(label: 'Plus tard', onPressed: close),
            if (!_noSettingsScreen)
              AppDialogButton(
                label: 'Ouvrir les réglages',
                onPressed: _openSettings,
              ),
            AppDialogButton(
              label: 'Réessayer',
              primary: true,
              autofocus: true,
              onPressed: _install,
            ),
          ],
        );
      case _Step.failed:
        return AppDialog(
          title: 'Mise à jour impossible',
          message: 'Le téléchargement ou l\'installation de la version '
              '$version a échoué. Vérifie la connexion et l\'espace libre.',
          actions: [
            AppDialogButton(label: 'Fermer', onPressed: close),
            AppDialogButton(
              label: 'Réessayer',
              primary: true,
              autofocus: true,
              onPressed: _download,
            ),
          ],
        );
    }
  }
}
