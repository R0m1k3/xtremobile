import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/theme/app_colors.dart';
import 'package:xtremobile/core/theme/app_theme.dart';
import 'package:xtremobile/core/utils/form_factor.dart';
import 'package:xtremobile/core/utils/group_label.dart';
import 'package:xtremobile/core/theme/glass.dart';
import 'package:xtremobile/features/iptv/screens/mobile_movie_detail_screen.dart';
import 'package:xtremobile/features/iptv/screens/mobile_series_detail_screen.dart';
import 'package:xtremobile/features/iptv/screens/native_player_screen.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';
import 'package:xtremobile/features/iptv/widgets/channel_card.dart';
import 'package:xtremobile/features/iptv/widgets/live_widgets.dart';
import 'package:xtremobile/mobile/providers/mobile_xtream_providers.dart';
import 'package:xtremobile/mobile/widgets/adaptive_grid.dart';
import 'package:xtremobile/mobile/widgets/mobile_poster_card.dart';
import 'package:xtremobile/mobile/widgets/tab_header_title.dart';

/// Opens [MobileGlobalSearchScreen].
Future<void> openGlobalSearch(BuildContext context, PlaylistConfig playlist) =>
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MobileGlobalSearchScreen(playlist: playlist),
      ),
    );

/// One search for the whole app: channels, films and series under the same
/// field. Each kind shows as soon as its own index answers.
class MobileGlobalSearchScreen extends ConsumerStatefulWidget {
  const MobileGlobalSearchScreen({super.key, required this.playlist});

  final PlaylistConfig playlist;

  /// Results kept per kind. On TV this is the only search: enough to find a
  /// title without the tab (10 rows of channels, 10 of posters).
  static const int channelLimit = 40;
  static const int posterLimit = 70;

  @override
  ConsumerState<MobileGlobalSearchScreen> createState() =>
      _MobileGlobalSearchScreenState();
}

class _MobileGlobalSearchScreenState
    extends ConsumerState<MobileGlobalSearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _fieldFocus = FocusNode();
  final FocusNode _boxFocus = FocusNode(debugLabel: 'global search box');
  Timer? _debounce;

  String _query = '';
  bool _editing = true;

  List<model.Channel>? _channels;
  List<model.VodItem>? _movies;
  List<model.Series>? _series;

  /// Kinds still being searched for [_query].
  int _pending = 0;

  /// Kinds whose catalogue could not be read for [_query].
  int _failed = 0;

  ValueListenable<int?>? _progress;

  /// French groups per kind, read once: their titles come first.
  Future<_HomeGroups>? _homeGroups;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fieldFocus.requestFocus();
      SystemChannels.textInput.invokeMethod('TextInput.show');
      _warm();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _fieldFocus.dispose();
    _boxFocus.dispose();
    super.dispose();
  }

  Future<XtreamServiceMobile> get _service =>
      ref.read(mobileXtreamServiceProvider(widget.playlist).future);

  /// Starts the three indexes while the first letters are typed.
  Future<void> _warm() async {
    try {
      final service = await _service;
      unawaited(service.channelIndex().then((_) {}, onError: (_) {}));
      unawaited(service.movieIndex().then((_) {}, onError: (_) {}));
      unawaited(service.seriesIndex().then((_) {}, onError: (_) {}));
      if (mounted) setState(() => _progress = service.movieIndexProgress);
    } catch (_) {}
  }

  Future<_HomeGroups> _loadHomeGroups(XtreamServiceMobile service) async {
    Future<Set<String>> french(
      Future<List<model.Category>> Function() load,
    ) async {
      try {
        return {
          for (final c in await load())
            if (GroupLabel.parse(c.categoryName).isFrench) c.categoryId,
        };
      } catch (_) {
        return const {};
      }
    }

    final sets = await Future.wait([
      french(service.getLiveCategories),
      french(service.getVodCategories),
      french(service.getSeriesCategories),
    ]);
    return _HomeGroups(sets[0], sets[1], sets[2]);
  }

  void _onChanged(String text) {
    final query = text.trim();
    _debounce?.cancel();
    setState(() {
      _query = query;
      if (query.length < 2) {
        _channels = _movies = _series = null;
        _pending = 0;
        _failed = 0;
      }
    });
    if (query.length < 2) return;
    _debounce = Timer(
      const Duration(milliseconds: 500),
      () => _search(query),
    );
  }

  Future<void> _search(String query) async {
    setState(() {
      _pending = 3;
      _failed = 0;
    });

    final XtreamServiceMobile service;
    final _HomeGroups home;
    try {
      service = await _service;
      home = await (_homeGroups ??= _loadHomeGroups(service));
    } catch (_) {
      if (mounted && _query == query) {
        setState(() {
          _pending = 0;
          _failed = 3;
        });
      }
      return;
    }

    Future<void> run<T>(
      Future<List<T>> Function() find,
      void Function(List<T> found) keep,
    ) async {
      List<T>? found;
      try {
        found = await find();
      } catch (_) {}
      if (!mounted || _query != query) return;
      setState(() {
        _pending--;
        if (found == null) {
          _failed++;
        } else {
          keep(found);
        }
      });
    }

    await Future.wait([
      run<model.Channel>(
        () => service.searchChannels(
          query,
          homeCategoryIds: home.live,
          limit: MobileGlobalSearchScreen.channelLimit,
        ),
        (found) => _channels = found,
      ),
      run<model.VodItem>(
        () => service.searchMovies(
          query,
          homeCategoryIds: home.movies,
          limit: MobileGlobalSearchScreen.posterLimit,
        ),
        (found) => _movies = found,
      ),
      run<model.Series>(
        () => service.searchSeries(
          query,
          homeCategoryIds: home.series,
          limit: MobileGlobalSearchScreen.posterLimit,
        ),
        (found) => _series = found,
      ),
    ]);
  }

  void _openChannel(int index) {
    final channels = _channels!;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NativePlayerScreen(
          streamId: channels[index].streamId,
          title: channels[index].name,
          playlist: widget.playlist,
          streamType: model.StreamType.live,
          // ▲▼ in the player goes through the other channels found.
          channels: channels,
          initialIndex: index,
        ),
      ),
    );
  }

  void _open(Widget screen) {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
  }

  String? _rating(String raw) {
    final value = double.tryParse(raw);
    return value == null || value <= 0 ? null : value.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final tv = FormFactors.of(context) == FormFactor.tv;
    final side = tv ? 48.0 : AdaptiveGrid.horizontalPadding;
    final channels = _channels ?? const <model.Channel>[];
    final movies = _movies ?? const <model.VodItem>[];
    final series = _series ?? const <model.Series>[];
    final found = channels.length + movies.length + series.length;
    final asked = _query.length >= 2;

    Widget heading(String title, int count) => SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12),
          sliver: SliverToBoxAdapter(child: SectionTitle(title, count: count)),
        );
    EdgeInsets section() => EdgeInsets.fromLTRB(side, 0, side, 20);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AmbientBackground(
        child: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: CatalogHeader(
                  title: 'Recherche',
                  count: asked && found > 0 ? found : null,
                  backLabel: 'Retour',
                  onBack: () => Navigator.maybePop(context),
                  searchController: _controller,
                  searchFocusNode: _fieldFocus,
                  searchBoxFocusNode: _boxFocus,
                  searchHint: 'Chaîne, film ou série',
                  isSearchEditing: _editing,
                  isSearching: _pending > 0,
                  showSearchOnTv: true,
                  onSearchChanged: _onChanged,
                  onStartEditing: () => setState(() => _editing = true),
                  onStopEditing: () => setState(() => _editing = false),
                  onClear: () {
                    _controller.clear();
                    _onChanged('');
                  },
                ),
              ),
              if (channels.isNotEmpty) ...[
                heading('Chaînes', channels.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.categoryTiles(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => ChannelCard(
                        name: channels[index].name,
                        image: channels[index].streamIcon,
                        onPressed: () => _openChannel(index),
                      ),
                      childCount: channels.length,
                    ),
                  ),
                ),
              ],
              if (movies.isNotEmpty) ...[
                heading('Films', movies.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.posters(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final movie = movies[index];
                        return MobilePosterCard(
                          title: movie.name,
                          imageUrl: movie.streamIcon,
                          rating: _rating(movie.rating),
                          onTap: () => _open(
                            MobileMovieDetailScreen(
                              movie: movie,
                              playlist: widget.playlist,
                            ),
                          ),
                        );
                      },
                      childCount: movies.length,
                    ),
                  ),
                ),
              ],
              if (series.isNotEmpty) ...[
                heading('Séries', series.length),
                SliverPadding(
                  padding: section(),
                  sliver: SliverGrid(
                    gridDelegate: AdaptiveGrid.posters(context),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = series[index];
                        return MobilePosterCard(
                          title: item.name,
                          imageUrl: item.cover,
                          rating: _rating(item.rating),
                          placeholderIcon: Icons.layers_outlined,
                          onTap: () => _open(
                            MobileSeriesDetailScreen(
                              series: item,
                              playlist: widget.playlist,
                            ),
                          ),
                        );
                      },
                      childCount: series.length,
                    ),
                  ),
                ),
              ],
              if (!asked)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 4, side, 0),
                    child: Text(
                      'Deux lettres suffisent. Les chaînes, les films et les '
                      'séries sont cherchés en même temps, la France d\'abord.',
                      style: AppTheme.body(
                        fontSize: 15,
                        height: 1.45,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                )
              else if (found == 0)
                SliverToBoxAdapter(
                  child: CatalogSearchState(
                    searching: _pending > 0,
                    failed: _failed == 3,
                    done: _pending == 0,
                    emptyText: 'Rien trouvé pour « $_query »',
                    unit: 'films',
                    progress: _progress,
                  ),
                )
              else if (_pending > 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 0, side, 0),
                    child: Text(
                      'Recherche dans le reste du catalogue…',
                      style: AppTheme.body(
                        fontSize: 14,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeGroups {
  const _HomeGroups(this.live, this.movies, this.series);

  final Set<String> live;
  final Set<String> movies;
  final Set<String> series;
}
