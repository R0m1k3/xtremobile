import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'core/theme/app_theme.dart';
import 'core/providers/theme_provider.dart';
import 'features/iptv/screens/mobile_playlist_screen.dart';
import 'features/iptv/screens/mobile_dashboard_screen.dart';
import 'core/models/playlist_config.dart';
import 'core/database/hive_service.dart';
import 'core/utils/startup_profiler.dart';
import 'core/utils/device_info.dart';
import 'core/utils/perf_log.dart';

/// Android-optimized entry point for XtremFlow IPTV
/// No authentication - direct access to playlist selection
void main() {
  if (!kReleaseMode) {
    _start();
    return;
  }
  // Release: nothing is written to the device log (the code has about a
  // hundred `print`, each one a write on a TV's slow storage).
  debugPrint = (String? message, {int? wrapWidth}) {};
  runZoned(
    _start,
    zoneSpecification: ZoneSpecification(print: (_, __, ___, ____) {}),
  );
}

Future<void> _start() async {
  StartupProfiler.start('app_init');

  WidgetsFlutterBinding.ensureInitialized();
  StartupProfiler.mark('flutter_binding_init');

  // Initialize MediaKit (required for video playback)
  MediaKit.ensureInitialized();
  StartupProfiler.mark('media_kit_init');

  // Storage, device model and form factor do not depend on each other:
  // started together, the first picture waits for the slowest one only.
  await Future.wait([
    HiveService.init().then((_) => StartupProfiler.mark('hive_init')),
    DeviceInfo().init().then<void>(
      (_) => StartupProfiler.mark('device_info_init'),
      onError: (Object e) {
        debugPrint('XtremFlow: DeviceInfo init failed: $e');
      },
    ),
    FormFactors.init().then((_) => StartupProfiler.mark('form_factor_init')),
  ]);

  final initTime = StartupProfiler.elapsed('app_init');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    PerfLog.record(
      'Démarrage',
      StartupProfiler.elapsed('app_init'),
      'dont ${initTime.inMilliseconds} ms avant la première image',
    );
    StartupProfiler.reportAll();
  });

  runApp(const ProviderScope(child: XtremFlowApp()));
}

class XtremFlowApp extends ConsumerWidget {
  const XtremFlowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeState = ref.watch(themeProvider);

    return MaterialApp(
      title: 'XtremFlow IPTV',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeState.themeMode,
      // Start directly at playlist selection (no auth)
      home: const MobilePlaylistScreen(),
      onGenerateRoute: (settings) {
        // Handle navigation to dashboard with playlist
        if (settings.name == '/dashboard') {
          final playlist = settings.arguments as PlaylistConfig?;
          if (playlist != null) {
            return MaterialPageRoute(
              builder: (context) => MobileDashboardScreen(playlist: playlist),
            );
          }
        }
        return null;
      },
    );
  }
}
