import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;

/// NorthLive channels, fetched by the app itself (no server to install).
///
/// - Catalogue: webflix.life (`/api/tv`), kept a day on the device.
/// - Playing: the app asks webflix for the channel's player page, then
///   northlive.lol for a tokened address (valid about an hour); the player
///   asks again every 27 minutes.
/// - Dead streams: [NorthliveHealthNotifier] tries the channels in the
///   background, a few at a time, and remembers the result; dead channels
///   are hidden.

/// Stream ids of NorthLive channels start with this prefix (`northlive:slug`):
/// they have no Xtream EPG.
const northlivePrefix = 'northlive:';

bool isNorthliveId(String streamId) => streamId.startsWith(northlivePrefix);

const _webflix = 'https://webflix.life';
const _north = 'https://northlive.lol';
const northliveUserAgent = 'Mozilla/5.0 (Linux; Android 11) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0 Safari/537.36';

/// An address to play, with its token's end.
class NorthlivePlay {
  const NorthlivePlay({
    required this.url,
    required this.server,
    this.expiresAt,
  });

  final String url;

  /// Server (variant) slug that answered.
  final String server;
  final DateTime? expiresAt;
}

class NorthliveChannel {
  const NorthliveChannel({
    required this.id,
    required this.name,
    required this.country,
    required this.categories,
    required this.logo,
  });

  final String id;
  final String name;
  final String country;
  final List<String> categories;
  final String logo;

  String get slug => id.startsWith(northlivePrefix)
      ? id.substring(northlivePrefix.length)
      : id;

  String get streamId => '$northlivePrefix$slug';

  /// Group shown in the app: the country, or « International ».
  String get group => country.isEmpty ? 'International' : country;

  factory NorthliveChannel.fromJson(Map<String, dynamic> json) {
    return NorthliveChannel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      country: json['country']?.toString() ?? '',
      categories: [
        for (final c in (json['categories'] as List?) ?? const []) c.toString(),
      ],
      logo: json['logo']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'country': country,
        'categories': categories,
        'logo': logo,
      };

  /// The same channel in the app's Live TV model, so the usual rows and
  /// player show it.
  model.Channel toChannel() => model.Channel(
        streamId: streamId,
        num: '',
        name: name,
        streamType: 'live',
        streamIcon: logo,
        categoryId: group,
        categoryName: categories.isEmpty ? group : categories.join(' · '),
      );
}

class NorthliveCatalog {
  NorthliveCatalog({required this.channels, required this.fetchedAt});

  final List<NorthliveChannel> channels;
  final DateTime fetchedAt;

  late final Map<String, NorthliveChannel> _byStreamId = {
    for (final c in channels) c.streamId: c,
  };

  NorthliveChannel? byStreamId(String streamId) => _byStreamId[streamId];

  /// Groups (countries) of [visible] channels, largest first; France leads.
  List<MapEntry<String, List<NorthliveChannel>>> groups(
    bool Function(NorthliveChannel) visible,
  ) {
    final map = <String, List<NorthliveChannel>>{};
    for (final c in channels) {
      if (visible(c)) (map[c.group] ??= []).add(c);
    }
    return map.entries.toList()
      ..sort((a, b) {
        if (a.key == 'France') return -1;
        if (b.key == 'France') return 1;
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
  }
}

// ─── HTTP ──────────────────────────────────────────────────────────────────

/// What a channel's player page gives: its servers and the keys to ask
/// northlive.lol for an address.
class _PlayerPage {
  _PlayerPage(this.apiKey, this.playToken, this.servers);

  final String? apiKey;
  final String? playToken;

  /// Server slugs, the provider's main one first.
  final List<String> servers;
  final DateTime at = DateTime.now();
}

class NorthliveClient {
  NorthliveClient._();
  static final instance = NorthliveClient._();

  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
      headers: {'User-Agent': northliveUserAgent, 'Accept': '*/*'},
    ),
  );

  /// northlive.lol answers 429 when asked too fast: background checks keep
  /// 350 ms between two calls, a channel being opened skips the queue.
  DateTime _next = DateTime(0);

  Future<void> _throttle() async {
    final now = DateTime.now();
    final at = _next.isAfter(now) ? _next : now;
    _next = at.add(const Duration(milliseconds: 350));
    final wait = at.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }

  Future<Response<String>?> _get(
    String url, {
    Map<String, String>? headers,
    bool urgent = false,
  }) =>
      _send(() => _dio.get<String>(url, options: Options(headers: headers)),
          urgent);

  Future<Response<String>?> _send(
    Future<Response<String>> Function() call,
    bool urgent,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!urgent) await _throttle();
      try {
        final r = await call();
        if (r.statusCode == 429) {
          final pause = Duration(seconds: urgent ? 1 : 5 * (attempt + 1));
          _next = DateTime.now().add(pause);
          await Future<void>.delayed(pause);
          continue;
        }
        return r;
      } on DioException catch (e) {
        debugPrint('NorthLive: ${e.requestOptions.uri.host}: ${e.type}');
        if (attempt == 2) return null;
      }
    }
    return null;
  }

  Map<String, dynamic>? _json(Response<String>? r) {
    if (r == null || r.statusCode != 200 || r.data == null) return null;
    try {
      final d = jsonDecode(r.data!);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  /// Every channel of webflix.life, page after page.
  Future<List<NorthliveChannel>> catalog() async {
    const page = 120;
    final out = <String, NorthliveChannel>{};
    var offset = 0;
    while (true) {
      final d = _json(await _get(
        '$_webflix/api/tv?limit=$page&offset=$offset',
        headers: {'Referer': '$_webflix/tv', 'Accept': 'application/json'},
        urgent: true,
      ));
      if (d == null) throw Exception('Catalogue webflix injoignable');
      final list = (d['channels'] as List?) ?? const [];
      for (final c in list) {
        if (c is Map<String, dynamic>) {
          final ch = NorthliveChannel.fromJson(c);
          if (ch.id.isNotEmpty) out[ch.id] = ch;
        }
      }
      final total = (d['total'] as num?)?.toInt() ?? out.length;
      offset += page;
      if (offset >= total || list.isEmpty) break;
    }
    return out.values.toList();
  }

  final _pages = <String, _PlayerPage>{};

  Future<_PlayerPage?> _playerPage(String slug, {bool urgent = false}) async {
    final cached = _pages[slug];
    if (cached != null &&
        DateTime.now().difference(cached.at) < const Duration(minutes: 10)) {
      return cached;
    }
    final d = _json(await _get(
      '$_webflix/api/tv/northlive-player?slug=${Uri.encodeQueryComponent(slug)}'
      '&format=json',
      headers: {'Referer': '$_webflix/tv', 'Accept': 'application/json'},
      urgent: urgent,
    ));
    final playerUrl = d?['playerUrl']?.toString() ?? '';
    if (playerUrl.isEmpty) return null;
    final html = await _get(
      playerUrl,
      headers: {'Referer': '$_webflix/', 'Accept': 'text/html'},
      urgent: urgent,
    );
    if (html == null || html.statusCode != 200 || html.data == null) {
      return null;
    }
    final text = html.data!;
    final apiKey = RegExp(r'api_key=([^&]+)').firstMatch(playerUrl)?.group(1);
    final playToken =
        RegExp(r'PLAY_TOKEN\s*=\s*"([^"]+)"').firstMatch(text)?.group(1);
    final primary =
        RegExp(r'PRIMARY_SLUG\s*=\s*"([^"]+)"').firstMatch(text)?.group(1);
    final servers = <String>[];
    final m =
        RegExp(r'VARIANTS\s*=\s*(\[.*?\])\s*;', dotAll: true).firstMatch(text);
    if (m != null) {
      try {
        for (final v in jsonDecode(m.group(1)!) as List) {
          final s = v is Map ? v['slug']?.toString() ?? '' : '';
          if (s.isNotEmpty) servers.add(s);
        }
      } catch (_) {}
    }
    if (primary != null && servers.remove(primary)) servers.insert(0, primary);
    if (servers.isEmpty) return null;
    return _pages[slug] = _PlayerPage(apiKey, playToken, servers);
  }

  Future<String?> _playUrl(_PlayerPage page, String server,
      {bool urgent = false}) async {
    final key = page.apiKey;
    final d = _json(await _send(
      () => _dio.post<String>(
        '$_north/api/v1/index.php?route=play_url',
        data: jsonEncode({
          'slug': server,
          if (key != null) 'api_key': key,
          if (page.playToken != null) 'play_token': page.playToken,
        }),
        options: Options(
          contentType: 'application/json',
          headers: {
            'Referer': '$_north/',
            'Origin': _north,
            if (key != null) 'Authorization': 'Bearer $key',
          },
        ),
      ),
      urgent,
    ));
    if (d == null || d['success'] != true) return null;
    return _fixPt(d['url']?.toString() ?? '');
  }

  /// True when [url] serves a non-empty HLS playlist.
  Future<bool> probe(String url, {bool urgent = false}) async {
    final r = await _get(url, headers: {'Referer': '$_north/'}, urgent: urgent);
    final text = r?.statusCode == 200 ? (r!.data ?? '').trimLeft() : '';
    return text.startsWith('#EXTM3U') &&
        (text.contains('#EXTINF') || text.contains('#EXT-X-STREAM-INF'));
  }

  /// A working address for [slug]: [preferred] server first, then the
  /// others starting at [skip]. Null when no server serves the stream.
  Future<NorthlivePlay?> resolve(
    String slug, {
    String? preferred,
    int skip = 0,
    bool urgent = false,
  }) async {
    final page = await _playerPage(slug, urgent: urgent);
    if (page == null) return null;
    final order = [...page.servers];
    if (preferred != null && order.remove(preferred))
      order.insert(0, preferred);
    final n = order.length;
    for (var i = 0; i < n; i++) {
      final server = order[(skip + i) % n];
      final url = await _playUrl(page, server, urgent: urgent);
      if (url == null || url.isEmpty) continue;
      if (!await probe(url, urgent: urgent)) continue;
      return NorthlivePlay(url: url, server: server, expiresAt: _expiry(url));
    }
    return null;
  }

  /// The API writes `&pt=` even when the address has no query string.
  static String _fixPt(String url) {
    if (!url.contains('?') && url.contains('&pt=')) {
      url = url.replaceFirst('&pt=', '?pt=');
    }
    final last = url.lastIndexOf('https://');
    return last > 0 ? url.substring(last) : url;
  }

  /// Nearest end among the address's tokens:
  /// tok = base64("slug:end:partner:sig"), pt = base64("5|slug|end|sig").
  static DateTime? _expiry(String url) {
    final q = Uri.tryParse(url)?.queryParametersAll ?? const {};
    final ends = <int>[];
    String decode(String s) {
      try {
        return utf8.decode(base64Url.decode(base64Url.normalize(s)),
            allowMalformed: true);
      } catch (_) {
        return '';
      }
    }

    for (final t in q['tok'] ?? const <String>[]) {
      final p = decode(t).split(':');
      if (p.length > 1) ends.add(int.tryParse(p[1]) ?? 0);
    }
    for (final t in q['pt'] ?? const <String>[]) {
      final p = decode(t).split('|');
      if (p.length > 2) ends.add(int.tryParse(p[2]) ?? 0);
    }
    ends.removeWhere((e) => e <= 0);
    if (ends.isEmpty) return null;
    ends.sort();
    return DateTime.fromMillisecondsSinceEpoch(ends.first * 1000);
  }
}

// ─── Catalogue ─────────────────────────────────────────────────────────────

const _boxName = 'northlive';

Future<Box<dynamic>> _box() => Hive.isBoxOpen(_boxName)
    ? Future.value(Hive.box<dynamic>(_boxName))
    : Hive.openBox<dynamic>(_boxName);

/// The webflix catalogue: shown from the device's copy at once, reloaded
/// when that copy is more than a day old.
class NorthliveCatalogNotifier extends AsyncNotifier<NorthliveCatalog> {
  /// The player reopens the stream with a new token this often.
  static const refreshEvery = Duration(minutes: 27);
  static const _keepFor = Duration(hours: 24);

  @override
  Future<NorthliveCatalog> build() async {
    final cached = await _cached();
    if (cached != null) {
      if (DateTime.now().difference(cached.fetchedAt) > _keepFor) {
        Future.microtask(refresh);
      }
      return cached;
    }
    return _fetch();
  }

  Future<NorthliveCatalog?> _cached() async {
    try {
      final box = await _box();
      final raw = box.get('catalog');
      if (raw is! String) return null;
      final d = jsonDecode(raw) as Map<String, dynamic>;
      return NorthliveCatalog(
        channels: [
          for (final c in d['channels'] as List)
            NorthliveChannel.fromJson(c as Map<String, dynamic>),
        ],
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(d['at'] as int),
      );
    } catch (e) {
      debugPrint('NorthLive: cached catalogue unreadable: $e');
      return null;
    }
  }

  Future<NorthliveCatalog> _fetch() async {
    final channels = await NorthliveClient.instance.catalog();
    final catalog =
        NorthliveCatalog(channels: channels, fetchedAt: DateTime.now());
    final box = await _box();
    await box.put(
      'catalog',
      jsonEncode({
        'at': catalog.fetchedAt.millisecondsSinceEpoch,
        'channels': [for (final c in channels) c.toJson()],
      }),
    );
    return catalog;
  }

  /// Reload in place; the previous list stays on screen if it fails.
  Future<void> refresh() async {
    try {
      state = AsyncData(await _fetch());
    } catch (e) {
      debugPrint('NorthLive: refresh failed: $e');
      if (!state.hasValue) state = AsyncError(e, StackTrace.current);
    }
  }

  /// A new address for [streamId] (the player calls it at start, on every
  /// token renewal, and with a higher [serverIndex] after a cut).
  Future<NorthlivePlay?> play(String streamId, {int serverIndex = 0}) async {
    final slug = streamId.startsWith(northlivePrefix)
        ? streamId.substring(northlivePrefix.length)
        : streamId;
    final health = ref.read(northliveHealthProvider.notifier);
    final play = await NorthliveClient.instance.resolve(
      slug,
      preferred: health.serverOf(streamId),
      skip: serverIndex,
      urgent: true,
    );
    health.record(streamId, play);
    return play;
  }
}

final northliveCatalogProvider =
    AsyncNotifierProvider<NorthliveCatalogNotifier, NorthliveCatalog>(
  NorthliveCatalogNotifier.new,
);

// ─── Dead streams ──────────────────────────────────────────────────────────

/// Last check of a channel: alive (with the server that answered) or dead.
class NorthliveHealth {
  const NorthliveHealth({required this.alive, required this.at, this.server});

  final bool alive;
  final DateTime at;
  final String? server;

  /// Alive channels are checked again after 6 h, dead ones after 2 h.
  bool get fresh =>
      DateTime.now().difference(at) <
      (alive ? const Duration(hours: 6) : const Duration(hours: 2));
}

/// Remembers which channels play, and checks the others in the background
/// while the NorthLive screen is open (2 at a time, the group being viewed
/// first). A channel that fails is hidden; it comes back once it plays again.
class NorthliveHealthNotifier extends Notifier<Map<String, NorthliveHealth>> {
  static const _workers = 2;

  final _queue = <NorthliveChannel>[];
  var _running = 0;
  var _paused = false;
  var _active = false;

  @override
  Map<String, NorthliveHealth> build() {
    ref.onDispose(stop);
    _load();
    return const {};
  }

  Future<void> _load() async {
    final box = await _box();
    final raw = box.get('health');
    if (raw is! String) return;
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      state = {
        for (final e in d.entries)
          e.key: NorthliveHealth(
            alive: e.value['ok'] == true,
            at: DateTime.fromMillisecondsSinceEpoch(e.value['at'] as int),
            server: e.value['s'] as String?,
          ),
        ...state,
      };
    } catch (_) {}
  }

  Timer? _saveTimer;

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), () async {
      final box = await _box();
      await box.put(
        'health',
        jsonEncode({
          for (final e in state.entries)
            e.key: {
              'ok': e.value.alive,
              'at': e.value.at.millisecondsSinceEpoch,
              if (e.value.server != null) 's': e.value.server,
            },
        }),
      );
    });
  }

  /// Hidden: the last check found no working server.
  bool isDead(String streamId) => state[streamId]?.alive == false;

  String? serverOf(String streamId) => state[streamId]?.server;

  void record(String streamId, NorthlivePlay? play) {
    state = {
      ...state,
      streamId: NorthliveHealth(
        alive: play != null,
        at: DateTime.now(),
        server: play?.server ?? state[streamId]?.server,
      ),
    };
    _save();
  }

  /// Check every channel not checked recently, [first] ones before the rest.
  void check(
    List<NorthliveChannel> all, {
    List<NorthliveChannel> first = const [],
  }) {
    _active = true;
    final seen = <String>{};
    _queue
      ..clear()
      ..addAll([
        for (final c in [...first, ...all])
          if (seen.add(c.streamId) && !(state[c.streamId]?.fresh ?? false)) c,
      ]);
    _pump();
  }

  /// Paused while a channel plays, so checks never compete with it.
  set paused(bool value) {
    _paused = value;
    if (!value) _pump();
  }

  void stop() {
    _active = false;
    _queue.clear();
    _saveTimer?.cancel();
  }

  void _pump() {
    while (_active && !_paused && _running < _workers && _queue.isNotEmpty) {
      final c = _queue.removeAt(0);
      _running++;
      NorthliveClient.instance
          .resolve(c.slug, preferred: serverOf(c.streamId))
          .then((play) => record(c.streamId, play))
          .catchError((Object e) => debugPrint('NorthLive: check $e'))
          .whenComplete(() {
        _running--;
        _pump();
      });
    }
  }
}

final northliveHealthProvider =
    NotifierProvider<NorthliveHealthNotifier, Map<String, NorthliveHealth>>(
  NorthliveHealthNotifier.new,
);
