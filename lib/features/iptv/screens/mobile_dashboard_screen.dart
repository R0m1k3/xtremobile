import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/mobile/widgets/mobile_scaffold.dart';
import 'package:xtremobile/mobile/theme/mobile_theme.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_live_tv_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_movies_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_series_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_settings_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_resume_tab.dart';
import 'package:xtremobile/features/iptv/widgets/app_update_dialog.dart';
import 'package:xtremobile/features/iptv/screens/mobile_global_search_screen.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';

class MobileDashboardScreen extends ConsumerStatefulWidget {
  final PlaylistConfig playlist;

  const MobileDashboardScreen({
    super.key,
    required this.playlist,
  });

  @override
  ConsumerState<MobileDashboardScreen> createState() =>
      _MobileDashboardScreenState();
}

class _MobileDashboardScreenState extends ConsumerState<MobileDashboardScreen> {
  final Set<int> _opened = {};

  @override
  void initState() {
    super.initState();
    // Once the first screen is up, not in its way.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(seconds: 3), () {
        if (mounted) offerUpdateAtLaunch(context, ref);
      });
    });
  }

  Widget _lazy(int index, Widget Function() build) =>
      _opened.contains(index) ? build() : const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(mobileDashboardIndexProvider);

    // A tab is built the first time it is opened (Films and Séries no longer
    // load their groups while Direct is starting), then stays alive in the
    // IndexedStack so its scroll position and search survive tab switches.
    _opened.add(currentIndex);
    return Theme(
      data: MobileTheme.themeOf(context),
      child: MobileScaffold(
        currentIndex: currentIndex,
        onIndexChanged: (index) {
          ref.read(mobileDashboardIndexProvider.notifier).state = index;
        },
        onSearch: () => openGlobalSearch(context, widget.playlist),
        child: IndexedStack(
          index: currentIndex,
          children: [
            // Tab 0: Live TV - stays alive to preserve channel list scroll position
            _lazy(
              0,
              () => MobileLiveTVTab(
                key: const PageStorageKey('live_tv_tab'),
                playlist: widget.playlist,
              ),
            ),
            // Tab 1: Movies - stays alive to preserve search and filter state
            _lazy(
              1,
              () => MobileMoviesTab(
                key: const PageStorageKey('movies_tab'),
                playlist: widget.playlist,
              ),
            ),
            // Tab 2: Series - stays alive to preserve series browsing state
            _lazy(
              2,
              () => MobileSeriesTab(
                key: const PageStorageKey('series_tab'),
                playlist: widget.playlist,
              ),
            ),
            // Tab 3: Settings - stays alive to preserve settings scroll position
            _lazy(
              3,
              () => MobileSettingsTab(
                key: const PageStorageKey('settings_tab'),
                playlist: widget.playlist,
              ),
            ),
            // Tab 4: Reprendre (shown before Réglages, see mobile_scaffold)
            _lazy(
              MobileResumeTab.tabIndex,
              () => MobileResumeTab(
                key: const PageStorageKey('resume_tab'),
                playlist: widget.playlist,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
