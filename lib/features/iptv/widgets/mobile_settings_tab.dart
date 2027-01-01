import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:xtremobile/core/widgets/app_dialog.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';
import 'package:xtremobile/mobile/widgets/tv_focusable.dart';
import 'package:xtremobile/mobile/widgets/mobile_scaffold.dart';
import 'package:xtremobile/core/widgets/xtremflow_mark.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/services/app_update_service.dart';
import 'package:xtremobile/features/iptv/widgets/app_update_dialog.dart';
import 'package:xtremobile/features/iptv/services/video_layer.dart';
import 'package:xtremobile/core/utils/perf_log.dart';
import 'package:xtremobile/core/theme/app_decorations.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/features/iptv/screens/backup_transfer_screen.dart';
import 'package:xtremobile/features/iptv/screens/mobile_playlist_selection_screen.dart';

/// Simplified mobile settings tab - optimized for TV remote control
/// Version de l'application lue dans le paquet installé (pubspec.yaml).
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
});

class MobileSettingsTab extends ConsumerStatefulWidget {
  const MobileSettingsTab({super.key, this.playlist});

  /// The open playlist, for its subscription line.
  final PlaylistConfig? playlist;

  @override
  ConsumerState<MobileSettingsTab> createState() => _MobileSettingsTabState();
}

class _MobileSettingsTabState extends ConsumerState<MobileSettingsTab> {
  late TextEditingController _liveTvController;
  late TextEditingController _moviesController;
  late TextEditingController _seriesController;
  late TextEditingController _xmltvController;
  bool _initialized = false;
  bool _isRefreshingCache = false;

  @override
  void initState() {
    super.initState();
    _liveTvController = TextEditingController();
    _moviesController = TextEditingController();
    _seriesController = TextEditingController();
    _xmltvController = TextEditingController();
  }

  @override
  void dispose() {
    _liveTvController.dispose();
    _moviesController.dispose();
    _seriesController.dispose();
    _xmltvController.dispose();
    super.dispose();
  }

  void _syncControllers(MobileSettings settings) {
    if (!_initialized) {
      _liveTvController.text = settings.liveTvKeywords.join(', ');
      _moviesController.text = settings.moviesKeywords.join(', ');
      _seriesController.text = settings.seriesKeywords.join(', ');
      _xmltvController.text = settings.xmltvUrl;
      _initialized = true;
    }
  }

  List<String> _parseKeywords(String text) {
    return text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(mobileSettingsProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_initialized) _syncControllers(settings);
    });

    final tv = FormFactors.of(context) == FormFactor.tv;
    final list = SafeArea(
      child: ListView(
        padding: tv
            ? const EdgeInsets.fromLTRB(48, 16, 48, 28)
            : const EdgeInsets.all(16),
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                const SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(child: XtremFlowMark(height: 30)),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Xtremobile Mobile',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppDecorations.textPrimary(context),
                      ),
                    ),
                    Text(
                      ref.watch(appVersionProvider).maybeWhen(
                            data: (v) => 'Version $v',
                            orElse: () => 'Version',
                          ),
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppDecorations.textSecondary(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          ..._buildAccountAndUpdate(),

          // === APPARENCE ===
          _buildSectionHeader('Apparence'),

          _buildSettingItem(
            icon: Icons.access_time,
            title: 'Afficher l\'heure',
            value: settings.showClock ? 'Activé' : 'Désactivé',
            onTap: () => ref
                .read(mobileSettingsProvider.notifier)
                .toggleShowClock(!settings.showClock),
          ),

          const SizedBox(height: 24),

          // === LECTURE VIDEO ===
          _buildSectionHeader('Lecture Vidéo'),

          _buildSettingItem(
            icon: Icons.memory,
            title: 'Décodeur Vidéo',
            subtitle: _getDecoderSubtitle(settings.decoderMode),
            value: _getDecoderValue(settings.decoderMode),
            onTap: () {
              final modes = ['auto', 'mediacodec', 'no'];
              final currentIndex = modes.indexOf(settings.decoderMode);
              final nextIndex = (currentIndex + 1) % modes.length;
              ref
                  .read(mobileSettingsProvider.notifier)
                  .setDecoderMode(modes[nextIndex]);
            },
          ),

          _buildSettingItem(
            icon: Icons.speed,
            title: 'Buffer (Cache)',
            subtitle: settings.bufferDuration == 0
                ? 'Automatique'
                : '${settings.bufferDuration} secondes',
            value: settings.bufferDuration == 0
                ? 'Auto'
                : '${settings.bufferDuration}s',
            onTap: () {
              final buffers = [0, 15, 30, 60];
              final currentIndex = buffers.indexOf(settings.bufferDuration);
              final nextIndex = (currentIndex + 1) % buffers.length;
              ref
                  .read(mobileSettingsProvider.notifier)
                  .setBufferDuration(buffers[nextIndex]);
            },
          ),

          if (VideoLayer.supported)
            _buildSettingItem(
              icon: Icons.live_tv,
              title: 'Affichage du direct',
              subtitle: settings.nativeLiveVideo
                  ? 'La puce vidéo affiche les chaînes en plein écran. En cas d’écran noir, passez en mode classique.'
                  : 'Pour les chaînes RAW qui saccadent, essayez le mode natif.',
              value: settings.nativeLiveVideo ? 'Natif' : 'Classique',
              onTap: () => ref
                  .read(mobileSettingsProvider.notifier)
                  .setNativeLiveVideo(!settings.nativeLiveVideo),
            ),

          _buildSettingItem(
            icon: Icons.sync,
            title: 'Synchro son / image (direct)',
            subtitle: settings.avSyncMode == 'legacy'
                ? 'Ancien mode : le son et l\'image jouent chacun de leur côté'
                : 'L\'image suit le son et se recale si elle prend du retard',
            value: settings.avSyncMode == 'legacy' ? 'Ancien' : 'Auto',
            onTap: () => ref.read(mobileSettingsProvider.notifier).setAvSyncMode(
                  settings.avSyncMode == 'legacy' ? 'auto' : 'legacy',
                ),
          ),

          const SizedBox(height: 24),

          // === GUIDE TV (EPG) ===
          _buildSectionHeader('Guide TV (EPG)'),

          _buildSettingItem(
            icon: Icons.public,
            title: 'EPG communautaire',
            subtitle: 'Repli quand le fournisseur ne renvoie aucun programme',
            value: settings.useCommunityEpg ? 'Activé' : 'Désactivé',
            onTap: () => ref
                .read(mobileSettingsProvider.notifier)
                .toggleCommunityEpg(!settings.useCommunityEpg),
          ),

          _buildSettingItem(
            icon: Icons.link,
            title: 'URL XMLTV personnalisée',
            subtitle: settings.xmltvUrl.isEmpty
                ? 'Aucune — xmltv.php du fournisseur, puis source communautaire'
                : settings.xmltvUrl,
            value: settings.xmltvUrl.isEmpty ? 'Ajouter' : 'Modifier',
            onTap: () => _showKeyboardDialog(
              'URL XMLTV',
              _xmltvController,
              (val) =>
                  ref.read(mobileSettingsProvider.notifier).setXmltvUrl(val),
            ),
          ),

          const SizedBox(height: 24),

          // === FILTRES ===
          _buildSectionHeader('Filtres de Contenu'),

          _buildFilterInput(
            label: 'TV en Direct',
            hint: 'Ex: FR, HD, SPORT',
            icon: Icons.live_tv,
            currentKeywords: settings.liveTvKeywords,
            controller: _liveTvController,
            onChanged: (val) {
              ref
                  .read(mobileSettingsProvider.notifier)
                  .setLiveTvKeywords(_parseKeywords(val));
            },
          ),

          _buildFilterInput(
            label: 'Films',
            hint: 'Ex: FR, VF, 4K',
            icon: Icons.movie,
            currentKeywords: settings.moviesKeywords,
            controller: _moviesController,
            onChanged: (val) {
              ref
                  .read(mobileSettingsProvider.notifier)
                  .setMoviesKeywords(_parseKeywords(val));
            },
          ),

          _buildFilterInput(
            label: 'Séries',
            hint: 'Ex: FR, VF',
            icon: Icons.tv,
            currentKeywords: settings.seriesKeywords,
            controller: _seriesController,
            onChanged: (val) {
              ref
                  .read(mobileSettingsProvider.notifier)
                  .setSeriesKeywords(_parseKeywords(val));
            },
          ),

          const SizedBox(height: 24),

          // === CACHE ===
          _buildSectionHeader('Cache'),

          _buildSettingItem(
            icon: _isRefreshingCache ? Icons.hourglass_empty : Icons.refresh,
            title: 'Forcer l\'actualisation',
            subtitle: 'Recharge chaînes, films, séries et EPG',
            value: _isRefreshingCache ? '...' : 'Appuyer',
            onTap: _isRefreshingCache ? null : _refreshCache,
          ),

          _buildSettingItem(
            icon: Icons.speed,
            title: 'Temps de chargement',
            subtitle: 'Démarrage, groupes, index de recherche',
            value: 'Voir',
            onTap: _showLoadingTimes,
          ),

          const SizedBox(height: 24),

          // === ACCÈS ===
          _buildSectionHeader('Accès'),

          settings.northliveEnabled
              ? _buildSettingItem(
                  icon: Icons.satellite_alt_rounded,
                  title: 'NorthLive',
                  subtitle: 'Visible dans Direct',
                  value: 'Masquer',
                  onTap: () => ref
                      .read(mobileSettingsProvider.notifier)
                      .lockNorthlive(),
                )
              : _buildSettingItem(
                  icon: Icons.lock_outline,
                  title: 'Code d\'accès',
                  subtitle: 'Débloquer une fonction masquée',
                  value: 'Saisir',
                  onTap: _enterAccessCode,
                ),

          const SizedBox(height: 24),

          // === PLAYLIST ===
          _buildSectionHeader('Playlist'),

          _buildSettingItem(
            icon: Icons.playlist_play,
            title: 'Gérer les Playlists',
            subtitle: 'Ajouter, modifier, supprimer',
            value: '→',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      const MobilePlaylistSelectionScreen(manageMode: true),
                ),
              );
            },
          ),

          const SizedBox(height: 100),
        ],
      ),
    );
    if (!tv) return list;
    // TV: Back goes up to the menu, then to the Direct tab.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || ref.read(mobileDashboardIndexProvider) != 3) return;
        if (!TvMenu.focusIfAway()) {
          ref.read(mobileDashboardIndexProvider.notifier).state = 0;
        }
      },
      child: list,
    );
  }

  // === HELPER METHODS ===

  String _getDecoderSubtitle(String mode) {
    switch (mode) {
      case 'auto':
        return 'Automatique (Recommandé)';
      case 'mediacodec':
        return 'Matériel (Hardware)';
      case 'no':
        return 'Logiciel (Software)';
      default:
        return 'Automatique';
    }
  }

  String _getDecoderValue(String mode) {
    switch (mode) {
      case 'auto':
        return 'Auto';
      case 'mediacodec':
        return 'HW';
      case 'no':
        return 'SW';
      default:
        return 'Auto';
    }
  }

  Future<void> _refreshCache() async {
    setState(() => _isRefreshingCache = true);

    try {
      refreshFullCatalog(ref);
      // Brief pause so the tap visibly registers on a TV remote.
      await Future.delayed(const Duration(milliseconds: 600));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Chaînes, films, séries et EPG en cours de rechargement'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur : $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRefreshingCache = false);
    }
  }

  // === UI BUILDERS ===

  /// Subscription of the open playlist, and the app's own update.
  List<Widget> _buildAccountAndUpdate() {
    final playlist = widget.playlist;
    final account = playlist == null
        ? null
        : ref.watch(mobileAccountInfoProvider(playlist));
    final update = ref.watch(appUpdateProvider);
    final installed = ref.watch(appVersionProvider).valueOrNull;

    return [
      _buildSectionHeader('Application'),
      if (account != null)
        _buildSettingItem(
          icon: Icons.card_membership,
          title: 'Abonnement',
          subtitle: account.when(
            data: (info) => info == null
                ? ref
                        .read(mobileXtreamServiceProvider(playlist!))
                        .valueOrNull
                        ?.accountFailure
                        ?.message ??
                    'Le fournisseur ne donne pas cette information'
                : info.describe(),
            loading: () => 'Lecture…',
            error: (_, __) => 'Le fournisseur ne répond pas',
          ),
          value: account.valueOrNull?.statusLabel ?? '',
          onTap: () => ref.invalidate(mobileAccountInfoProvider(playlist!)),
        ),
      _buildSettingItem(
        icon: Icons.system_update_alt,
        title: 'Mise à jour',
        subtitle: update.when(
          data: (u) => u == null
              ? 'Version ${installed ?? ''} installée, la plus récente'
              : AppUpdateService.canInstallHere
                  ? 'Version ${u.version} disponible (${u.sizeLabel})'
                  : 'Version ${u.version} disponible',
          loading: () => 'Recherche…',
          error: (_, __) => 'Vérification impossible',
        ),
        value: update.valueOrNull == null
            ? 'Vérifier'
            : AppUpdateService.canInstallHere
                ? 'Installer'
                : '',
        onTap: () {
          final available = update.valueOrNull;
          if (available != null && AppUpdateService.canInstallHere) {
            showAppUpdateDialog(context, ref, available);
          } else {
            ref.invalidate(appUpdateProvider);
          }
        },
      ),
      const SizedBox(height: 24),
      _buildSectionHeader('Sauvegarde et transfert'),
      _buildSettingItem(
        icon: Icons.upload_rounded,
        title: 'Envoyer vers un autre appareil',
        subtitle: 'Favoris, listes, reprises et réglages, sur le même Wi-Fi '
            'ou en fichier (QR code)',
        value: '',
        onTap: () => _openTransfer(sending: true),
      ),
      _buildSettingItem(
        icon: Icons.download_rounded,
        title: 'Recevoir une sauvegarde',
        subtitle: 'Depuis un autre appareil XtremFlow ou un fichier',
        value: '',
        onTap: () => _openTransfer(sending: false),
      ),
      const SizedBox(height: 24),
    ];
  }

  void _openTransfer({required bool sending}) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => BackupTransferScreen(sending: sending),
      ),
    );
  }

  /// Last measured loading times ([PerfLog]): names what is slow on this
  /// device, and shows what a version gained.
  void _showLoadingTimes() {
    String format(Duration d) => d.inMilliseconds < 1000
        ? '${d.inMilliseconds} ms'
        : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

    showAppDialog<void>(
      context,
      builder: (dialogContext) => AppDialog(
        title: 'Temps de chargement',
        message: PerfLog.entries.value.isEmpty
            ? 'Rien de mesuré pour le moment.'
            : 'Dernière mesure de chaque étape depuis l\'ouverture.',
        content: PerfLog.entries.value.isEmpty
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in PerfLog.entries.value.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.key,
                                  style: Theme.of(dialogContext)
                                      .textTheme
                                      .bodyMedium,
                                ),
                                if (entry.value.detail.isNotEmpty)
                                  Text(
                                    entry.value.detail,
                                    style: Theme.of(dialogContext)
                                        .textTheme
                                        .bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Text(
                            format(entry.value.duration),
                            style: Theme.of(dialogContext)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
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

  Future<void> _enterAccessCode() async {
    final code = await showAppTextInput(
      context,
      title: 'Code d\'accès',
      obscure: true,
      keyboardType: TextInputType.number,
      confirmLabel: 'Valider',
    );
    if (code == null || !mounted) return;
    final ok =
        ref.read(mobileSettingsProvider.notifier).unlockNorthlive(code);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'NorthLive est maintenant dans Direct.' : 'Code incorrect.',
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 8),
      child: Text(
        title.toUpperCase(),
        style: AppTheme.eyebrow(
          fontSize: 12,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildSettingItem({
    required IconData icon,
    required String title,
    String? subtitle,
    required String value,
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TVFocusable(
        onPressed: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon,
                  color: Theme.of(context).colorScheme.primary, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: AppDecorations.textPrimary(context),
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: AppDecorations.textSecondary(context),
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  value,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterInput({
    required String label,
    required String hint,
    required IconData icon,
    required List<String> currentKeywords,
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
  }) {
    final hasFilters = currentKeywords.isNotEmpty;
    final subtitle = hasFilters
        ? currentKeywords.join(', ')
        : 'Aucun filtre (Tout afficher)';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TVFocusable(
        onPressed: () {
          // Open keyboard dialog for text input
          _showKeyboardDialog(label, controller, onChanged);
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon,
                  color: Theme.of(context).colorScheme.primary, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: AppDecorations.textPrimary(context),
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: hasFilters
                            ? Theme.of(context).colorScheme.primary
                            : AppDecorations.textSecondary(context),
                        fontSize: 12,
                        fontWeight:
                            hasFilters ? FontWeight.w600 : FontWeight.normal,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(Icons.edit,
                  color: AppDecorations.textSecondary(context), size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showKeyboardDialog(
    String label,
    TextEditingController controller,
    ValueChanged<String> onChanged,
  ) async {
    final value = await showAppTextInput(
      context,
      title: 'Filtres $label',
      initialValue: controller.text,
      hint: 'Séparez par des virgules',
      confirmLabel: 'Sauvegarder',
    );
    if (value == null || !mounted) return;
    controller.text = value;
    onChanged(value);
  }
}
