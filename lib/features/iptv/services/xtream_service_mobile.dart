/// Xtream Codes API Service - Mobile Version
///
/// Handles Xtream API communication with batching and caching optimizations
/// for mobile platforms. Designed for performance with TiviMate-level efficiency.
library;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:io';
import '../models/xtream_models.dart' as model;
import 'package:xtremobile/core/utils/serial_queue.dart';
import 'package:xtremobile/core/api/dns_resolver.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'xmltv_service.dart';
import 'package:xtremobile/core/models/vod_info.dart';
import 'package:xtremobile/core/models/epg_programme.dart';
import 'catalog_cache.dart';
import 'catalog_failure.dart';
import 'catalog_search.dart';
import 'package:xtremobile/core/utils/perf_log.dart';

/// Counting semaphore used to cap concurrent EPG requests.
class _Semaphore {
  _Semaphore(this.maxConcurrent);

  final int maxConcurrent;
  int _current = 0;
  final _waiting = <Completer<void>>[];

  Future<void> acquire() {
    if (_current < maxConcurrent) {
      _current++;
      return Future.value();
    }
    final completer = Completer<void>();
    _waiting.add(completer);
    return completer.future;
  }

  void release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
      return;
    }
    if (_current > 0) _current--;
  }
}

/// EPG cache entry with TTL
class _EpgCacheEntry {
  final Map<String, model.ShortEPG> data;
  final DateTime timestamp;
  static const int ttlSeconds = 3600; // 1 hour TTL

  _EpgCacheEntry(this.data) : timestamp = DateTime.now();

  bool get isExpired =>
      DateTime.now().difference(timestamp).inSeconds > ttlSeconds;
}

/// Default community XMLTV guides, used only when the provider has no EPG of
/// its own. Ordered by preference; the first one that yields programmes wins.
const List<XmltvSource> kDefaultPublicXmltvSources = [
  XmltvSource(
    label: 'EPGShare FR1',
    url: 'https://epgshare01.online/epgshare01/epg_ripper_FR1.xml.gz',
  ),
];

/// Xtream API Service for Mobile
///
/// Optimized for Android with:
/// - Batch EPG loading (N+1 prevention)
/// - Provider-level caching with TTL
/// - XMLTV fallback when the provider serves no EPG
/// - Configurable timeouts and retries
/// - Memory-efficient streaming
class XtreamServiceMobile {
  final String cacheDir;

  /// Replaced with the configured instance in [setPlaylistAsync]; initialised
  /// eagerly so [dispose] is safe even if the service was never configured.
  Dio _dio = Dio();
  String _baseUrl = '';
  String _username = '';
  String _password = '';

  // Batch EPG cache to prevent N+1 queries
  final Map<String, _EpgCacheEntry> _epgBatchCache = {};

  // In-flight batch requests to deduplicate concurrent calls
  final Map<String, Future<Map<String, model.ShortEPG>>> _inFlightBatches = {};

  /// A channel grid asks for EPG one tile at a time, so a screenful fires ~30
  /// simultaneous `player_api.php` calls. Many Xtream panels rate-limit past a
  /// handful of parallel connections and answer with errors, which empties the
  /// EPG of the whole grid. Requests are therefore funnelled in small packets.
  static final _Semaphore _epgGate = _Semaphore(3);

  /// streamId → channel, populated by [getLiveChannels].
  ///
  /// The XMLTV fallback matches on `epg_channel_id` / channel name, neither of
  /// which the per-stream EPG calls carry — this index supplies them without
  /// changing any call site.
  final Map<String, model.Channel> _channelIndex = {};

  /// Last non-empty live lists, keyed by category id ('' = all channels).
  ///
  /// The fetchers swallow errors and return `[]`, so a refresh attempted while
  /// the network is down (typically right after a TV wakes from standby) would
  /// otherwise replace a good list with an empty screen.
  // ── Catalogue lists: memory, then the disk copy, then the provider ────

  /// A disk copy younger than this is shown without asking the provider; an
  /// older one is still shown at once, and refreshed in the background.
  static const Duration _catalogFreshFor = Duration(hours: 6);

  /// Groups whose content stays in memory, per kind (live, films, series).
  static const int _memoryGroups = 8;

  CatalogCache? _catalog;
  final Map<String, List<Object>> _memory = {};
  final Map<String, Future<List<Object>>> _catalogLoading = {};
  final Set<String> _catalogRefreshing = {};
  final Map<String, List<Object>> _stale = {};

  /// When each list in memory left the provider (the disk copy's age counts).
  final Map<String, DateTime> _fetchedAt = {};

  /// Disk copies written before these instants are ignored (key prefix →
  /// instant of the last « Actualiser »), until their files are deleted.
  final Map<String, DateTime> _ignoreDiskBefore = {};
  int _catalogEpoch = 0;

  static String _catalogKey(String action, String categoryId) =>
      categoryId.isEmpty ? action : '$action.$categoryId';

  void _remember(String key, List<Object> items) {
    _memory.remove(key);
    _memory[key] = items;
    if (!key.contains('.')) return;
    final prefix = '${key.split('.').first}.';
    final sameKind = _memory.keys.where((k) => k.startsWith(prefix)).toList();
    for (var i = 0; i < sameKind.length - _memoryGroups; i++) {
      _memory.remove(sameKind[i]);
    }
  }

  static List<T> _parseAll<T extends Object>(
    List<dynamic> raw,
    T? Function(dynamic json) parse,
  ) {
    final items = <T>[];
    for (final entry in raw) {
      try {
        final item = parse(entry);
        if (item != null) items.add(item);
      } catch (_) {
        // One malformed entry must not empty the whole group.
      }
    }
    return items;
  }

  /// Why the last request for this list failed; null when it was answered
  /// (even by an empty list) or never made.
  CatalogFailure? failureOf(String action, [String categoryId = '']) =>
      _failures[_catalogKey(action, categoryId)];

  final Map<String, CatalogFailure> _failures = {};

  /// Same, for the subscription ([getAccountInfo]).
  CatalogFailure? get accountFailure => _accountFailure;
  CatalogFailure? _accountFailure;

  Future<List<dynamic>> _fetchList(
    String action,
    String categoryId,
    Duration timeout,
  ) async {
    final key = _catalogKey(action, categoryId);
    try {
      final response = await _dio.get(
        '$_baseUrl/player_api.php',
        queryParameters: {
          'username': _username,
          'password': _password,
          'action': action,
          if (categoryId.isNotEmpty) 'category_id': categoryId,
        },
        options: Options(receiveTimeout: timeout, sendTimeout: timeout),
      );
      final data = response.data;
      if (response.statusCode == 200 && data is List) {
        _failures.remove(key);
        return data;
      }
      _failures[key] = CatalogFailure.ofResponse(response.statusCode, data);
      if (kDebugMode) {
        print('⚠️ $action: status ${response.statusCode}, ${data.runtimeType}');
      }
    } catch (e) {
      _failures[key] = CatalogFailure.ofError(e);
      if (kDebugMode) print('❌ $action failed: $e');
    }
    return const [];
  }

  Future<CachedList?> _readDisk(String key) async {
    final cached = await _catalog?.read(key);
    if (cached == null) return null;
    for (final entry in _ignoreDiskBefore.entries) {
      if (key.startsWith(entry.key) && cached.savedAt.isBefore(entry.value)) {
        return null;
      }
    }
    return cached;
  }

  /// One list of the catalogue. The disk copy makes the groups and their
  /// content appear at once when the app opens; the provider is only asked
  /// when there is no copy, or in the background when the copy is old.
  Future<List<T>> _catalogList<T extends Object>(
    String action,
    T? Function(dynamic json) parse, {
    String categoryId = '',
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final key = _catalogKey(action, categoryId);
    final inMemory = _memory[key];
    if (inMemory != null) {
      _remember(key, inMemory);
      return inMemory as List<T>;
    }
    final loading = _catalogLoading[key];
    if (loading != null) return (await loading) as List<T>;

    final future = _loadCatalogList<T>(action, categoryId, parse, timeout);
    _catalogLoading[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_catalogLoading[key], future)) _catalogLoading.remove(key);
    }
  }

  Future<List<T>> _loadCatalogList<T extends Object>(
    String action,
    String categoryId,
    T? Function(dynamic json) parse,
    Duration timeout,
  ) async {
    final key = _catalogKey(action, categoryId);
    final epoch = _catalogEpoch;
    final watch = Stopwatch()..start();

    final cached = await _readDisk(key);
    if (cached != null) {
      final items = _parseAll<T>(cached.items, parse);
      if (items.isNotEmpty) {
        if (epoch == _catalogEpoch) {
          _remember(key, items);
          _fetchedAt[key] = DateTime.now().subtract(cached.age);
        }
        PerfLog.record(_perfLabel(action), watch.elapsed, 'copie enregistrée');
        if (cached.age > _catalogFreshFor) {
          unawaited(_refreshCatalogList<T>(action, categoryId, parse, timeout));
        }
        return items;
      }
    }

    final raw = await _fetchList(action, categoryId, timeout);
    final items = _parseAll<T>(raw, parse);
    if (items.isNotEmpty) {
      if (epoch == _catalogEpoch) {
        _remember(key, items);
        _fetchedAt[key] = DateTime.now();
        _stale.remove(key);
        unawaited(_catalog?.write(key, raw));
      }
      PerfLog.record(_perfLabel(action), watch.elapsed, 'fournisseur');
      return items;
    }

    // The provider did not answer: the list from before « Actualiser ».
    final before = _stale[key];
    if (before != null) return before as List<T>;
    final old = await _catalog?.read(key);
    return old == null ? items : _parseAll<T>(old.items, parse);
  }

  /// Replaces an old copy without making anyone wait: the next opening of
  /// the group shows the new list.
  Future<void> _refreshCatalogList<T extends Object>(
    String action,
    String categoryId,
    T? Function(dynamic json) parse,
    Duration timeout,
  ) async {
    final key = _catalogKey(action, categoryId);
    if (!_catalogRefreshing.add(key)) return;
    final epoch = _catalogEpoch;
    try {
      final raw = await _fetchList(action, categoryId, timeout);
      final items = _parseAll<T>(raw, parse);
      if (items.isEmpty || epoch != _catalogEpoch) return;
      _remember(key, items);
      _fetchedAt[key] = DateTime.now();
      await _catalog?.write(key, raw);
    } finally {
      _catalogRefreshing.remove(key);
    }
  }

  static String _perfLabel(String action) => switch (action) {
        'get_live_categories' => 'Groupes Direct',
        'get_live_streams' => 'Chaînes d\'un groupe',
        'get_vod_categories' => 'Groupes Films',
        'get_vod_streams' => 'Films d\'un groupe',
        'get_series_categories' => 'Groupes Séries',
        'get_series' => 'Séries d\'un groupe',
        _ => action,
      };

  /// Forgets the lists whose key starts with [prefix] (`get_live`,
  /// `get_vod`, `get_series`; everything when empty): « Actualiser » must
  /// reach the provider, not the copy.
  ///
  /// The copies are kept aside, not deleted: when the provider does not
  /// answer, the previous list is better than an empty screen.
  void clearCatalog([String prefix = '']) {
    _catalogEpoch++;
    _memory.removeWhere((key, items) {
      if (!key.startsWith(prefix)) return false;
      _stale[key] = items;
      return true;
    });
    _catalogLoading.removeWhere((key, _) => key.startsWith(prefix));
    _fetchedAt.removeWhere((key, _) => key.startsWith(prefix));
    _ignoreDiskBefore[prefix] = DateTime.now();
  }

  late final XmltvService _xmltv = XmltvService(cacheDir);

  /// User-provided XMLTV URL (empty = not configured).
  String _customXmltvUrl = '';

  /// Whether the community guides may be used as the last resort.
  bool _allowPublicXmltv = true;

  /// Set once every XMLTV source has failed, so a channel grid does not retry
  /// a multi-megabyte download for each of its tiles.
  bool _xmltvExhausted = false;

  XtreamServiceMobile(this.cacheDir);

  /// Label of the XMLTV source currently backing the fallback, if any.
  String? get xmltvSourceLabel => _xmltv.loadedSourceLabel;

  /// Configure the XMLTV fallback. Safe to call at any time.
  void setXmltvConfig({String? customUrl, bool? allowPublicFallback}) {
    final normalizedUrl = customUrl?.trim() ?? _customXmltvUrl;
    final changed = normalizedUrl != _customXmltvUrl ||
        (allowPublicFallback ?? _allowPublicXmltv) != _allowPublicXmltv;

    _customXmltvUrl = normalizedUrl;
    _allowPublicXmltv = allowPublicFallback ?? _allowPublicXmltv;

    if (changed) {
      // Sources changed — drop the "nothing works" latch and any indexed guide
      // so the new configuration is actually tried.
      _xmltvExhausted = false;
      _xmltv.clear();
      _epgBatchCache.clear();
    }
  }

  /// Initialize with playlist configuration
  Future<void> setPlaylistAsync(PlaylistConfig config) async {
    _baseUrl = config.dns;
    _username = config.username;
    _password = config.password;

    // Create independent Dio for Xtream API (avoid ApiClient baseUrl issues)
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 15),
      ),
    );

    // Warm the DNS entry for the panel host now, so the first zap does not pay
    // for resolution. Fire-and-forget: playback must never wait on this.
    _catalog = CatalogCache(cacheDir, '$_baseUrl|$_username');
    _memory.clear();
    _stale.clear();
    _failures.clear();
    _accountFailure = null;
    _catalogLoading.clear();
    _ignoreDiskBefore.clear();
    unawaited(CatalogCache.prune(cacheDir));

    unawaited(prewarmHost());

    if (kDebugMode) {
      print('✅ [XtreamServiceMobile] Initialized with URL: $_baseUrl');
    }
  }

  /// Resolve and pre-connect to the panel host.
  ///
  /// Opens a bare TCP/TLS socket and closes it immediately: no HTTP request is
  /// issued, so this never consumes one of the provider's connection slots,
  /// while still leaving the DNS entry cached and the route warm.
  Future<void> prewarmHost() async {
    final uri = Uri.tryParse(_baseUrl);
    if (uri == null || uri.host.isEmpty) return;

    try {
      await DnsResolver.resolve(
        uri.host,
      ).timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      // DNS pre-resolution is best effort.
    }

    final isSecure = uri.scheme == 'https';
    final port = uri.hasPort ? uri.port : (isSecure ? 443 : 80);

    try {
      final socket = isSecure
          ? await SecureSocket.connect(
              uri.host,
              port,
              timeout: const Duration(milliseconds: 1200),
              onBadCertificate: (_) => true,
            )
          : await Socket.connect(
              uri.host,
              port,
              timeout: const Duration(milliseconds: 1200),
            );
      socket.destroy();
      if (kDebugMode) print('🔥 [Prewarm] ${uri.host}:$port ready');
    } catch (e) {
      if (kDebugMode) print('⚠️ [Prewarm] ${uri.host}:$port failed: $e');
    }
  }

  /// Get live channels for a category (with batch EPG support)
  /// If categoryId is empty, fetches ALL channels from all categories
  ///
  /// Falls back to the last good list for this category when the fetch fails.
  Future<List<model.Channel>> getLiveChannels(String categoryId) async {
    final channels = await _catalogList<model.Channel>(
      'get_live_streams',
      _parseLiveChannel,
      categoryId: categoryId,
      timeout: const Duration(seconds: 15),
    );
    for (final channel in channels) {
      _channelIndex[channel.streamId] = channel;
    }
    return channels;
  }

  static model.Channel? _parseLiveChannel(dynamic json) {
    final channel = model.Channel.fromJson(json);
    return isSeparatorChannel(channel.name) ? null : channel;
  }

  /// Asks the provider again for one live group when its list is older than
  /// [olderThan]. Event channels (sport, PPV) carry the match in their name,
  /// which changes during the day.
  ///
  /// Returns true when the list changed (names, logos, order, channels added
  /// or gone): the caller then reloads the screen, which reads the new list
  /// from memory at once. A failed fetch keeps the current list.
  Future<bool> refreshLiveChannels(
    String categoryId, {
    Duration olderThan = Duration.zero,
  }) async {
    final key = _catalogKey('get_live_streams', categoryId);
    final at = _fetchedAt[key];
    if (at != null && DateTime.now().difference(at) < olderThan) return false;
    if (!_catalogRefreshing.add(key)) return false;
    final epoch = _catalogEpoch;
    try {
      final raw = await _fetchList(
        'get_live_streams',
        categoryId,
        const Duration(seconds: 15),
      );
      final items = _parseAll<model.Channel>(raw, _parseLiveChannel);
      if (items.isEmpty || epoch != _catalogEpoch) return false;
      final before = _memory[key];
      _remember(key, items);
      _fetchedAt[key] = DateTime.now();
      for (final channel in items) {
        _channelIndex[channel.streamId] = channel;
      }
      unawaited(_catalog?.write(key, raw));
      return before is! List<model.Channel> || !sameChannels(before, items);
    } finally {
      _catalogRefreshing.remove(key);
    }
  }

  /// Same channels, in the same order, with the same names and logos.
  @visibleForTesting
  static bool sameChannels(List<model.Channel> a, List<model.Channel> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].streamId != b[i].streamId ||
          a[i].name != b[i].name ||
          a[i].streamIcon != b[i].streamIcon) {
        return false;
      }
    }
    return true;
  }

  /// Get SHORT EPG for a SINGLE channel (legacy, avoid - use getBatchEPG instead)
  Future<model.ShortEPG> getShortEPG(String streamId) async {
    // For backward compatibility, but prefer batch loading
    final batch = await getBatchEPG([streamId]);
    return batch[streamId] ??
        model.ShortEPG(
          id: streamId,
          title: '',
          start: DateTime.now().toIso8601String(),
          end: DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
        );
  }

  /// Get SHORT EPG for MULTIPLE channels in ONE request
  ///
  /// This is the optimized method that prevents N+1 queries.
  /// Instead of 50 requests for 50 channels, this loads all at once.
  /// Results are cached for 1 hour to avoid repeated requests.
  Future<Map<String, model.ShortEPG>> getBatchEPG(
    List<String> streamIds,
  ) async {
    if (streamIds.isEmpty) return {};

    // Create cache key from sorted IDs for consistency
    final cacheKey = streamIds.toSet().toList()..sort();
    final cacheKeyStr = cacheKey.join(',');

    // Check if we have valid cached data
    final cached = _epgBatchCache[cacheKeyStr];
    if (cached != null && !cached.isExpired) {
      if (kDebugMode) {
        print('✅ EPG batch cache hit: ${streamIds.length} channels');
      }
      return cached.data;
    }

    // Check if this batch is already being loaded (deduplication)
    if (_inFlightBatches.containsKey(cacheKeyStr)) {
      if (kDebugMode) print('⏳ Reusing in-flight EPG batch request');
      return _inFlightBatches[cacheKeyStr]!;
    }

    // Load the batch
    final future = _loadEpgBatch(streamIds, cacheKeyStr);
    _inFlightBatches[cacheKeyStr] = future;

    try {
      final result = await future;
      _epgBatchCache[cacheKeyStr] = _EpgCacheEntry(result);
      return result;
    } finally {
      _inFlightBatches.remove(cacheKeyStr);
    }
  }

  /// The programme that follows [current] in [listings] (the earliest one
  /// starting at or after its end), for « À suivre ». Null when there is none.
  static model.ShortEPG? _nextListing(
    List<dynamic> listings,
    Map<String, dynamic> current,
    String streamId,
  ) {
    final end = DateTime.tryParse(current['end']?.toString() ?? '');
    if (end == null) return null;
    // A minute of slack: guides often chain 20:59:59 -> 21:00:00.
    final from = end.subtract(const Duration(minutes: 1));
    DateTime? best;
    Map<String, dynamic>? next;
    for (final item in listings) {
      if (item is! Map) continue;
      final start = DateTime.tryParse(item['start']?.toString() ?? '');
      if (start == null || start.isBefore(from)) continue;
      if (best == null || start.isBefore(best)) {
        best = start;
        next = Map<String, dynamic>.from(item);
      }
    }
    if (next == null) return null;
    final epg = model.ShortEPG.fromJson({...next, 'id': streamId});
    return epg.title.isEmpty ? null : epg;
  }

  /// Internal: Load EPG for a single stream
  /// NOTE: Xtream API get_short_epg only returns results for ONE stream_id at a time.
  /// Response format: {"epg_listings": [...]} where title/description are Base64 encoded.
  Future<Map<String, model.ShortEPG>> _loadEpgBatch(
    List<String> streamIds,
    String cacheKey,
  ) async {
    final result = <String, model.ShortEPG>{};

    // Load EPG for each stream_id individually (API doesn't support true batch)
    // Three at a time (the gate), not one after the other.
    Future<void> loadOne(String streamId) async {
      await _epgGate.acquire();
      try {
        final response = await _dio
            .get(
              '$_baseUrl/player_api.php',
              queryParameters: {
                'username': _username,
                'password': _password,
                'action': 'get_short_epg',
                'stream_id': streamId,
              },
              options: Options(
                receiveTimeout: const Duration(seconds: 10),
                sendTimeout: const Duration(seconds: 10),
              ),
            )
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200 && response.data is Map) {
          final data = response.data as Map;
          final listings = data['epg_listings'];

          if (listings is List && listings.isNotEmpty) {
            // Find the currently airing program
            final now = DateTime.now();
            Map<String, dynamic>? current;

            for (final item in listings) {
              if (item is! Map) continue;
              try {
                final start = DateTime.parse(item['start'].toString());
                final end = DateTime.parse(item['end'].toString());
                if (now.isAfter(start) && now.isBefore(end)) {
                  current = Map<String, dynamic>.from(item);
                  break;
                }
              } catch (_) {}
            }

            // Fallback to first entry if no current program found
            current ??= Map<String, dynamic>.from(listings.first as Map);

            result[streamId] = model.ShortEPG.fromJson({
              ...current,
              'id': streamId,
            }, next: _nextListing(listings, current, streamId));
          }
        }
      } catch (e) {
        if (kDebugMode) print('⚠️ EPG failed for $streamId: $e');
      } finally {
        _epgGate.release();
      }
    }

    await Future.wait(streamIds.map(loadOne));

    // ── Fallback: whatever the provider could not answer for ──────────────
    final missing = streamIds
        .where((id) => !result.containsKey(id))
        .toList(growable: false);
    if (missing.isNotEmpty) {
      final recovered = await _resolveFromXmltv(missing);
      result.addAll(recovered);
      if (kDebugMode && recovered.isNotEmpty) {
        print(
          '📺 XMLTV fallback recovered ${recovered.length}/${missing.length} '
          'channels via "${_xmltv.loadedSourceLabel}"',
        );
      }
    }

    if (kDebugMode) {
      print('✅ EPG loaded: ${result.length}/${streamIds.length} channels');
    }
    return result;
  }

  /// XMLTV sources to try, in the order requested: the provider's own dump
  /// first (it is often populated even when `get_short_epg` is not), then the
  /// user's URL, then the community guides.
  List<XmltvSource> _xmltvSources() {
    return [
      XmltvSource(
        label: 'Fournisseur (xmltv.php)',
        url: '$_baseUrl/xmltv.php?username=$_username&password=$_password',
      ),
      if (_customXmltvUrl.isNotEmpty)
        XmltvSource(label: 'URL personnalisée', url: _customXmltvUrl),
      if (_allowPublicXmltv) ...kDefaultPublicXmltvSources,
    ];
  }

  /// Resolve missing EPG entries from the XMLTV index, loading it on demand.
  Future<Map<String, model.ShortEPG>> _resolveFromXmltv(
    List<String> streamIds,
  ) async {
    if (_xmltvExhausted) return {};

    // Nothing to match on: the channel list has not been loaded in this
    // session, so neither epg_channel_id nor the name is known.
    final known = streamIds
        .map((id) => _channelIndex[id])
        .whereType<model.Channel>()
        .toList();
    if (known.isEmpty) return {};

    try {
      final loaded = await _xmltv.ensureLoaded(_xmltvSources());
      if (!loaded) {
        _xmltvExhausted = true;
        return {};
      }
    } catch (e) {
      if (kDebugMode) print('⚠️ XMLTV load failed: $e');
      _xmltvExhausted = true;
      return {};
    }

    final resolved = <String, model.ShortEPG>{};
    for (final channel in known) {
      final epg = _xmltv.shortEpgFor(
        streamId: channel.streamId,
        epgChannelId: channel.epgChannelId,
        channelName: channel.name,
      );
      if (epg != null) resolved[channel.streamId] = epg;
    }
    return resolved;
  }

  /// Get live TV categories
  ///
  /// Falls back to the last good list when the fetch fails.
  Future<List<model.Category>> getLiveCategories() => _catalogList(
        'get_live_categories',
        (json) => model.Category.fromJson(json),
        timeout: const Duration(seconds: 15),
      );

  /// Get VOD categories
  Future<List<model.Category>> getVodCategories() => _catalogList(
        'get_vod_categories',
        (json) => model.Category.fromJson(json),
        timeout: const Duration(seconds: 15),
      );

  /// Get movies by category
  /// If categoryId is empty, fetches ALL movies from all categories
  Future<List<model.VodItem>> getMoviesByCategory(String categoryId) =>
      _catalogList(
        'get_vod_streams',
        (json) => model.VodItem.fromJson(json),
        categoryId: categoryId,
      );

  /// Get all movies
  // ─── Search ──────────────────────────────────────────────────────────────

  /// How long a search index stays in memory before it is fetched again.
  static const Duration _indexLifetime = Duration(hours: 6);

  CatalogIndex<model.VodItem>? _movieIndex;
  Future<CatalogIndex<model.VodItem>>? _movieIndexLoading;
  CatalogIndex<model.Series>? _seriesIndex;
  Future<CatalogIndex<model.Series>>? _seriesIndexLoading;

  /// Films (series) read so far while the catalogue is being indexed,
  /// `null` the rest of the time.
  final ValueNotifier<int?> movieIndexProgress = ValueNotifier(null);
  final ValueNotifier<int?> seriesIndexProgress = ValueNotifier(null);

  /// One index is downloaded and built at a time. The search over the whole
  /// app asks for three at once (films and series are ~75 MB of JSON each):
  /// side by side, they are more than a TV box has memory for.
  final SerialQueue _indexQueue = SerialQueue();

  String _apiUrl(String action) =>
      Uri.parse('$_baseUrl/player_api.php').replace(
        queryParameters: {
          'username': _username,
          'password': _password,
          'action': action,
        },
      ).toString();

  /// Every film, downloaded and indexed in a background isolate, then kept
  /// [_indexLifetime]. Safe to call early (search opened) to get ahead.
  Future<CatalogIndex<model.VodItem>> movieIndex() {
    final cached = _movieIndex;
    if (cached != null &&
        DateTime.now().difference(cached.builtAt) < _indexLifetime) {
      return Future.value(cached);
    }
    final url = _apiUrl('get_vod_streams');
    final watch = Stopwatch()..start();
    if (_movieIndexLoading == null) movieIndexProgress.value = 0;
    return _movieIndexLoading ??= _indexQueue.add(
      () => indexMoviesInBackground(
        url,
        onProgress: (read) => movieIndexProgress.value = read,
        cacheFile: _catalog?.fileFor('index_movies.gz').path,
      ),
    ).then((index) {
      _movieIndex = index;
      PerfLog.record(
        'Index de recherche Films',
        watch.elapsed,
        index.fromDisk ? 'copie enregistrée' : 'fournisseur',
      );
      if (kDebugMode) print('🔎 [Search] ${index.length} films indexed');
      return index;
    }).whenComplete(() {
      _movieIndexLoading = null;
      movieIndexProgress.value = null;
    });
  }

  CatalogIndex<model.Channel>? _channelSearchIndex;
  Future<CatalogIndex<model.Channel>>? _channelSearchIndexLoading;

  /// Same as [movieIndex] for the live channels of every group.
  Future<CatalogIndex<model.Channel>> channelIndex() {
    final cached = _channelSearchIndex;
    if (cached != null &&
        DateTime.now().difference(cached.builtAt) < _indexLifetime) {
      return Future.value(cached);
    }
    final watch = Stopwatch()..start();
    final url = _apiUrl('get_live_streams');
    return _channelSearchIndexLoading ??= _indexQueue.add(
      () => indexChannelsInBackground(
        url,
        cacheFile: _catalog?.fileFor('index_channels.gz').path,
      ),
    ).then((index) {
      _channelSearchIndex = index;
      PerfLog.record(
        'Index de recherche Chaînes',
        watch.elapsed,
        index.fromDisk ? 'copie enregistrée' : 'fournisseur',
      );
      return index;
    }).whenComplete(() => _channelSearchIndexLoading = null);
  }

  /// Channels whose name holds every word of [query]; those of
  /// [homeCategoryIds] (the French groups) first.
  Future<List<model.Channel>> searchChannels(
    String query, {
    Set<String> homeCategoryIds = const {},
    int limit = 300,
  }) async {
    final index = await channelIndex();
    final found = await index.search(
      query,
      limit: limit,
      preferred: (c) => homeCategoryIds.contains(c.categoryId),
    );
    for (final channel in found) {
      _channelIndex.putIfAbsent(channel.streamId, () => channel);
    }
    return found;
  }

  /// Same as [movieIndex] for series.
  Future<CatalogIndex<model.Series>> seriesIndex() {
    final cached = _seriesIndex;
    if (cached != null &&
        DateTime.now().difference(cached.builtAt) < _indexLifetime) {
      return Future.value(cached);
    }
    final url = _apiUrl('get_series');
    final watch = Stopwatch()..start();
    if (_seriesIndexLoading == null) seriesIndexProgress.value = 0;
    return _seriesIndexLoading ??= _indexQueue.add(
      () => indexSeriesInBackground(
        url,
        onProgress: (read) => seriesIndexProgress.value = read,
        cacheFile: _catalog?.fileFor('index_series.gz').path,
      ),
    ).then((index) {
      _seriesIndex = index;
      PerfLog.record(
        'Index de recherche Séries',
        watch.elapsed,
        index.fromDisk ? 'copie enregistrée' : 'fournisseur',
      );
      if (kDebugMode) print('🔎 [Search] ${index.length} series indexed');
      return index;
    }).whenComplete(() {
      _seriesIndexLoading = null;
      seriesIndexProgress.value = null;
    });
  }

  /// Films whose name holds every word of [query]; films of
  /// [homeCategoryIds] (the French groups) first.
  Future<List<model.VodItem>> searchMovies(
    String query, {
    Set<String> homeCategoryIds = const {},
    int limit = 300,
  }) async {
    final index = await movieIndex();
    return index.search(
      query,
      limit: limit,
      preferred: (m) => homeCategoryIds.contains(m.categoryId),
    );
  }

  /// Get all series
  /// Get series paginated / filtered by category
  Future<List<model.Series>> getSeriesPaginated({String? categoryId}) =>
      _catalogList(
        'get_series',
        (json) => model.Series.fromJson(json),
        categoryId: categoryId ?? '',
      );

  /// Get series categories
  Future<List<model.Category>> getSeriesCategories() => _catalogList(
        'get_series_categories',
        (json) => model.Category.fromJson(json),
        timeout: const Duration(seconds: 15),
      );

  /// Get series info
  Future<model.SeriesInfo?> getSeriesInfo(String seriesId) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/player_api.php',
        queryParameters: {
          'username': _username,
          'password': _password,
          'action': 'get_series_info',
          'series_id': seriesId,
        },
      );

      if (response.statusCode == 200 && response.data is Map) {
        final data = response.data as Map<String, dynamic>;
        final seriesModel = model.Series.fromJson(data['info'] ?? {});

        final episodesMap = <String, List<model.Episode>>{};
        if (data['episodes'] is Map) {
          final seasons = data['episodes'] as Map<String, dynamic>;
          seasons.forEach((seasonNum, episodesList) {
            if (episodesList is List) {
              episodesMap[seasonNum] = episodesList
                  .map((e) => model.Episode.fromJson(e as Map<String, dynamic>))
                  .toList();
            }
          });
        }

        return model.SeriesInfo(series: seriesModel, episodes: episodesMap);
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Clear cache
  /// The film's page (plot, cast, length, trailer), null when the provider
  /// has nothing. Kept in memory: going back to a film does not ask again.
  Future<VodInfo?> getVodInfo(String streamId) async {
    final known = _vodInfo[streamId];
    if (known != null) return known;
    try {
      final response = await _dio.get(
        '$_baseUrl/player_api.php',
        queryParameters: {
          'username': _username,
          'password': _password,
          'action': 'get_vod_info',
          'vod_id': streamId,
        },
        options: Options(receiveTimeout: const Duration(seconds: 12)),
      );
      final data = response.data;
      if (data is Map && data['info'] is Map) {
        final info = VodInfo.fromJson(data);
        if (_vodInfo.length >= 50) _vodInfo.remove(_vodInfo.keys.first);
        return _vodInfo[streamId] = info;
      }
    } catch (e) {
      if (kDebugMode) print('❌ vod info failed: $e');
    }
    return null;
  }

  final Map<String, VodInfo> _vodInfo = {};

  /// The subscription as the provider describes it (`player_api.php`
  /// without an action), null when it does not answer.
  Future<AccountInfo?> getAccountInfo() async {
    try {
      final response = await _dio.get(
        '$_baseUrl/player_api.php',
        queryParameters: {'username': _username, 'password': _password},
        options: Options(receiveTimeout: const Duration(seconds: 10)),
      );
      final data = response.data;
      if (data is Map && data['user_info'] is Map) {
        final info = data['user_info'] as Map;
        if (info['auth']?.toString() != '0') {
          _accountFailure = null;
          return AccountInfo.fromJson(info);
        }
      }
      _accountFailure = CatalogFailure.ofResponse(response.statusCode, data);
    } catch (e) {
      _accountFailure = CatalogFailure.ofError(e);
      if (kDebugMode) print('❌ account info failed: $e');
    }
    return null;
  }

  /// « Actualiser »: forgets everything, in memory and on disk.
  void clearCache() {
    clearCatalog();
    _clearMemory();
    unawaited(_catalog?.clear(prefix: 'index_'));
  }

  void _clearMemory() {
    _epgBatchCache.clear();
    _inFlightBatches.clear();
    _movieIndex = null;
    _seriesIndex = null;
    _channelSearchIndex = null;
    _guide.clear();
    _vodInfo.clear();
    _memory.clear();
    _catalogLoading.clear();
  }

  /// Drop the XMLTV index (keeps its disk cache) and allow a fresh attempt.
  void resetXmltv() {
    _xmltv.clear();
    _xmltvExhausted = false;
    _epgBatchCache.clear();
  }

  /// Get Live Stream URL
  /// A recording of [programme] on [streamId] (catch-up), when the provider
  /// keeps one. Xtream's form: `timeshift/<user>/<pass>/<minutes>/<start>/<id>`.
  String? getReplayUrl(String streamId, EpgProgramme programme) {
    // A little before and after the guide's times (often a few minutes off).
    final start = programme.replayStart;
    if (start.isEmpty) return null;
    final minutes = programme.replayMinutes;
    return '$_baseUrl/timeshift/$_username/$_password/$minutes/$start/'
        '$streamId.ts';
  }

  final Map<String, ({DateTime at, List<EpgProgramme> list})> _guide = {};

  /// The whole guide the provider has for [streamId] (past days with their
  /// catch-up mark, then the days to come), kept 30 min. Falls back to
  /// `get_short_epg` (what is coming only) when the table is empty.
  Future<List<EpgProgramme>> getEpgTable(String streamId) async {
    final kept = _guide[streamId];
    if (kept != null &&
        DateTime.now().difference(kept.at) < const Duration(minutes: 30)) {
      return kept.list;
    }
    Future<List<EpgProgramme>> ask(Map<String, String> query) async {
      await _epgGate.acquire();
      try {
        final response = await _dio.get(
          '$_baseUrl/player_api.php',
          queryParameters: {
            'username': _username,
            'password': _password,
            'stream_id': streamId,
            ...query,
          },
          options: Options(receiveTimeout: const Duration(seconds: 15)),
        );
        final data = response.data;
        return data is Map ? parseEpgListings(data['epg_listings']) : const [];
      } catch (_) {
        return const [];
      } finally {
        _epgGate.release();
      }
    }

    var list = await ask({'action': 'get_simple_data_table'});
    if (list.isEmpty) {
      list = await ask({'action': 'get_short_epg', 'limit': '40'});
    }
    _guide[streamId] = (at: DateTime.now(), list: list);
    return list;
  }

  String getLiveStreamUrl(String streamId) {
    return '$_baseUrl/live/$_username/$_password/$streamId.ts';
  }

  /// Get VOD Stream URL
  String getVodStreamUrl(String streamId, String extension) {
    return '$_baseUrl/movie/$_username/$_password/$streamId.$extension';
  }

  /// Get Series Stream URL
  String getSeriesStreamUrl(String streamId, String extension) {
    return '$_baseUrl/series/$_username/$_password/$streamId.$extension';
  }

  /// Series whose name holds every word of [query]; series of
  /// [homeCategoryIds] (the French groups) first.
  Future<List<model.Series>> searchSeries(
    String query, {
    Set<String> homeCategoryIds = const {},
    int limit = 300,
  }) async {
    final index = await seriesIndex();
    return index.search(
      query,
      limit: limit,
      preferred: (s) => homeCategoryIds.contains(s.categoryId),
    );
  }

  /// Dispose service resources
  void dispose() {
    // The disk copy stays: it is what makes the next start instant.
    _clearMemory();
    _channelIndex.clear();
    _xmltv.clear();
    _dio.close(force: true);
  }
}

/// `#### FRANCE VIP RAW ####`: a title some providers put at the top of each
/// group as a fake channel. It has no stream, so it is never listed.
/// What the provider says of the subscription.
class AccountInfo {
  const AccountInfo({
    required this.status,
    this.expiresAt,
    this.isTrial = false,
    this.activeConnections,
    this.maxConnections,
  });

  factory AccountInfo.fromJson(Map<dynamic, dynamic> json) {
    // Seconds since 1970, as a number or a string; null or 0 = no end date.
    final seconds = int.tryParse(json['exp_date']?.toString() ?? '') ?? 0;
    return AccountInfo(
      status: json['status']?.toString() ?? '',
      expiresAt: seconds > 0
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
          : null,
      isTrial: json['is_trial']?.toString() == '1',
      activeConnections: int.tryParse(json['active_cons']?.toString() ?? ''),
      maxConnections: int.tryParse(json['max_connections']?.toString() ?? ''),
    );
  }

  /// `Active`, `Expired`, `Banned`, `Disabled`.
  final String status;
  final DateTime? expiresAt;
  final bool isTrial;
  final int? activeConnections;
  final int? maxConnections;

  /// « Actif », « Expiré »… in the interface's language.
  String get statusLabel => switch (status.toLowerCase()) {
        'active' => isTrial ? 'Essai' : 'Actif',
        'expired' => 'Expiré',
        'banned' => 'Bloqué',
        'disabled' => 'Désactivé',
        '' => 'Inconnu',
        _ => status,
      };

  /// « Expire le 12/03/2027 (dans 98 jours) · 1 connexion sur 2 ».
  String describe({DateTime? now}) {
    final parts = <String>[];
    final end = expiresAt;
    if (end == null) {
      parts.add('Sans date de fin');
    } else {
      String two(int n) => n.toString().padLeft(2, '0');
      final date = '${two(end.day)}/${two(end.month)}/${end.year}';
      final days = end.difference(now ?? DateTime.now()).inDays;
      if (end.isBefore(now ?? DateTime.now())) {
        parts.add('Expiré le $date');
      } else if (days == 0) {
        parts.add('Expire aujourd\'hui ($date)');
      } else {
        parts.add('Expire le $date (dans $days jour${days > 1 ? 's' : ''})');
      }
    }
    final max = maxConnections;
    if (max != null && max > 0) {
      final used = activeConnections ?? 0;
      parts.add('$used connexion${used > 1 ? 's' : ''} sur $max');
    }
    return parts.join(' · ');
  }
}
