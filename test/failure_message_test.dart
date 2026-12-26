import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:xtremobile/core/models/iptv_models.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/features/iptv/services/catalog_failure.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_live_tv_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_movies_tab.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_series_tab.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';

/// A provider that gives no list, for [reason] (null = really empty).
class _EmptyService extends XtreamServiceMobile {
  _EmptyService(this.reason) : super('');
  final CatalogFailure? reason;

  @override
  Future<List<Category>> getLiveCategories() async => [];
  @override
  Future<List<Category>> getVodCategories() async => [];
  @override
  Future<List<Category>> getSeriesCategories() async => [];
  @override
  CatalogFailure? failureOf(String action, [String categoryId = '']) => reason;
}

void main() {
  late Directory temp;
  final playlist = PlaylistConfig(
    id: 'p',
    name: 'Test',
    dns: 'http://localhost',
    username: 'u',
    password: 'p',
    createdAt: DateTime(2026),
  );

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    temp = Directory.systemTemp.createTempSync('failure_message');
    Hive.init(temp.path);
    for (final box in [
      'mobile_settings',
      'mobile_watch_history',
      'mobile_favorites',
      'mobile_favorite_categories',
    ]) {
      await Hive.openBox(box);
    }
  });
  tearDownAll(() async {
    await Hive.close();
    temp.deleteSync(recursive: true);
  });
  tearDown(() => FormFactors.debugIsTv = false);

  Future<void> show(
    WidgetTester tester,
    Widget tab,
    CatalogFailure? reason,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mobileXtreamServiceProvider(playlist)
              .overrideWith((ref) async => _EmptyService(reason)),
        ],
        child: MaterialApp(home: Scaffold(body: tab)),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final tabs = <String, Widget Function()>{
    'Direct': () => MobileLiveTVTab(playlist: playlist),
    'Films': () => MobileMoviesTab(playlist: playlist),
    'Séries': () => MobileSeriesTab(playlist: playlist),
  };
  const screens = <String, (Size, bool)>{
    'téléphone': (Size(400, 850), false),
    'tablette': (Size(1200, 800), false),
    'TV': (Size(960, 540), true),
  };

  for (final tab in tabs.entries) {
    for (final screen in screens.entries) {
      testWidgets('${tab.key}, ${screen.key} : le refus est écrit à l\'écran',
          (tester) async {
        final (size, tv) = screen.value;
        FormFactors.debugIsTv = tv;
        await show(tester, tab.value(), CatalogFailure.refused, size);
        expect(find.text(CatalogFailure.refused.message), findsOneWidget);
        expect(find.text('Aucun groupe trouvé'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('${tab.key} : liste vraiment vide', (tester) async {
      await show(tester, tab.value(), null, const Size(400, 850));
      expect(find.text('Aucun groupe trouvé'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
