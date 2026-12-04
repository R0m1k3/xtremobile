import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../models/xtream_models.dart' as model;

/// Every film (or series) of a provider, ready to be searched.
///
/// Built off the UI thread: some providers list 190 000 films in a 77 MB
/// answer, which froze the whole app when it was downloaded, decoded and
/// filtered on the main isolate at every search.
class CatalogIndex<T> {
  CatalogIndex(this.items, this.keys) : builtAt = DateTime.now();

  final List<T> items;

  /// [items]' names, folded by [foldForSearch], same order.
  final List<String> keys;
  final DateTime builtAt;

  int get length => items.length;

  /// Items whose name holds every word of [query], those [preferred] says
  /// are ours (French groups) first, at most [limit]. Yields to the UI every
  /// few thousand names so typing stays smooth.
  Future<List<T>> search(
    String query, {
    int limit = 300,
    bool Function(T item)? preferred,
  }) async {
    final words =
        foldForSearch(query).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];

    final first = <T>[];
    final others = <T>[];
    for (var i = 0; i < keys.length; i++) {
      if (i % 4000 == 3999) await Future<void>.delayed(Duration.zero);
      final key = keys[i];
      var hit = true;
      for (final w in words) {
        if (!key.contains(w)) {
          hit = false;
          break;
        }
      }
      if (!hit) continue;
      final item = items[i];
      if (preferred != null && preferred(item)) {
        if (first.length < limit) first.add(item);
      } else if (others.length < limit) {
        others.add(item);
      }
      if (first.length >= limit) break;
    }
    return [...first, ...others].take(limit).toList();
  }
}

/// Lower case, no accents, single spaces: `L'Odyssée` → `l'odyssee`.
String foldForSearch(String text) {
  final lower = text.toLowerCase();
  final out = StringBuffer();
  var space = false;
  for (final rune in lower.runes) {
    final char = String.fromCharCode(rune);
    if (char.trim().isEmpty) {
      space = true;
      continue;
    }
    if (space && out.isNotEmpty) out.write(' ');
    space = false;
    out.write(_accents[char] ?? char);
  }
  return out.toString();
}

const Map<String, String> _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae', //
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i',
  'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o',
  'ö': 'o', 'ø': 'o', 'œ': 'oe', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ý': 'y', 'ÿ': 'y', '’': "'",
};

/// [buildMovieIndex] in a background isolate; [onProgress] gets the number
/// of films read so far (the download of a big catalogue takes a while on a
/// TV, the screen must show it moves).
Future<CatalogIndex<model.VodItem>> indexMoviesInBackground(
  String url, {
  void Function(int read)? onProgress,
}) =>
    _withProgress(onProgress, (send) => _runMovies(url, send));

/// [buildSeriesIndex] in a background isolate (see [indexMoviesInBackground]).
Future<CatalogIndex<model.Series>> indexSeriesInBackground(
  String url, {
  void Function(int read)? onProgress,
}) =>
    _withProgress(onProgress, (send) => _runSeries(url, send));

// Kept apart so the closure sent to the isolate captures [url] and [send]
// only, never the caller's objects (a Dio client or a callback cannot cross
// isolates: « object is unsendable »).
Future<CatalogIndex<model.VodItem>> _runMovies(String url, SendPort send) =>
    Isolate.run(() => buildMovieIndex(url, progress: send));

Future<CatalogIndex<model.Series>> _runSeries(String url, SendPort send) =>
    Isolate.run(() => buildSeriesIndex(url, progress: send));

Future<R> _withProgress<R>(
  void Function(int read)? onProgress,
  Future<R> Function(SendPort send) run,
) async {
  final port = ReceivePort();
  port.listen((message) {
    if (message is int) onProgress?.call(message);
  });
  try {
    return await run(port.sendPort);
  } finally {
    port.close();
  }
}

/// Downloads `get_vod_streams` and indexes it. Meant for `Isolate.run`: the
/// answer is decoded as it arrives (no 77 MB string in memory) and each film
/// is kept as a small [model.VodItem] as soon as it is read.
Future<CatalogIndex<model.VodItem>> buildMovieIndex(
  String url, {
  SendPort? progress,
}) {
  final strings = _Interner();
  return _download(url, (map) {
    if (!map.containsKey('stream_id')) return null;
    return model.VodItem(
      streamId: map['stream_id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      streamIcon: map['stream_icon']?.toString() ?? '',
      rating: strings.of(map['rating']?.toString() ?? ''),
      categoryId: strings.of(map['category_id']?.toString() ?? ''),
      categoryName: strings.of(map['category_name']?.toString() ?? ''),
      containerExtension:
          strings.of(map['container_extension']?.toString() ?? 'mp4'),
    );
  }, (item) => item.name, progress);
}

/// Same for `get_series`. The plot is left out (most of the 75 MB): the
/// series page reads it from `get_series_info`.
Future<CatalogIndex<model.Series>> buildSeriesIndex(
  String url, {
  SendPort? progress,
}) {
  final strings = _Interner();
  return _download(url, (map) {
    if (!map.containsKey('series_id')) return null;
    return model.Series(
      seriesId: map['series_id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      cover: map['cover']?.toString() ?? '',
      categoryId: strings.of(map['category_id']?.toString() ?? ''),
      categoryName: strings.of(map['category_name']?.toString() ?? ''),
      rating: strings.of(map['rating']?.toString() ?? '0'),
    );
  }, (item) => item.name, progress);
}

Future<CatalogIndex<T>> _download<T>(
  String url,
  T? Function(Map<String, dynamic> map) read,
  String Function(T item) nameOf,
  SendPort? progress,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}');
    }

    final items = <T>[];
    // Only top-level array entries are turned into items; nested maps
    // (none today) are left alone.
    final decoder = utf8.decoder.fuse(
      JsonDecoder((key, value) {
        if (key is int && value is Map<String, dynamic>) {
          final item = read(value);
          if (item != null) {
            items.add(item);
            if (items.length % 5000 == 0) progress?.send(items.length);
          }
          return null;
        }
        return value;
      }),
    );
    await response
        .transform(decoder)
        .drain<void>()
        .timeout(const Duration(minutes: 3));

    return CatalogIndex<T>(
      items,
      [for (final item in items) foldForSearch(nameOf(item))],
    );
  } finally {
    client.close(force: true);
  }
}

/// Shares the few distinct values repeated on every entry (category ids,
/// ratings, extensions) instead of keeping 190 000 copies.
class _Interner {
  final Map<String, String> _seen = {};
  String of(String value) => _seen.putIfAbsent(value, () => value);
}

/// [items] whose name holds every word of [query] (same rules as
/// [CatalogIndex.search]), for a list already in memory such as one group.
List<T> filterByName<T>(
  List<T> items,
  String query,
  String Function(T item) nameOf,
) {
  final words =
      foldForSearch(query).split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    for (final item in items)
      if (words.every(foldForSearch(nameOf(item)).contains)) item,
  ];
}
