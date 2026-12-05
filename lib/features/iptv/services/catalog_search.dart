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
  CatalogIndex(this.items, this.keys,
      {DateTime? builtAt, this.fromDisk = false})
      : builtAt = builtAt ?? DateTime.now();

  /// Read from the file kept on the device, not downloaded.
  final bool fromDisk;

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
///
/// With [cacheFile], the index is read from that file when it is younger
/// than [maxAge] (a few seconds instead of a 77 MB download at every start
/// of the app), and written there after a download.
Future<CatalogIndex<model.VodItem>> indexMoviesInBackground(
  String url, {
  void Function(int read)? onProgress,
  String? cacheFile,
  Duration maxAge = const Duration(hours: 24),
}) =>
    _withProgress(
      onProgress,
      (send) => _runMovies(url, send, cacheFile, maxAge),
    );

/// [buildSeriesIndex] in a background isolate (see [indexMoviesInBackground]).
Future<CatalogIndex<model.Series>> indexSeriesInBackground(
  String url, {
  void Function(int read)? onProgress,
  String? cacheFile,
  Duration maxAge = const Duration(hours: 24),
}) =>
    _withProgress(
      onProgress,
      (send) => _runSeries(url, send, cacheFile, maxAge),
    );

/// Every live channel of every group, same way (see
/// [indexMoviesInBackground]): what the search over the whole app reads.
Future<CatalogIndex<model.Channel>> indexChannelsInBackground(
  String url, {
  void Function(int read)? onProgress,
  String? cacheFile,
  Duration maxAge = const Duration(hours: 24),
}) =>
    _withProgress(
      onProgress,
      (send) => _runChannels(url, send, cacheFile, maxAge),
    );

// Kept apart so the closure sent to the isolate captures [url] and [send]
// only, never the caller's objects (a Dio client or a callback cannot cross
// isolates: « object is unsendable »).
Future<CatalogIndex<model.VodItem>> _runMovies(
  String url,
  SendPort send,
  String? cacheFile,
  Duration maxAge,
) =>
    Isolate.run(
      () => loadOrBuildIndex<model.VodItem>(
        cacheFile: cacheFile,
        maxAge: maxAge,
        build: () => buildMovieIndex(url, progress: send),
        toRow: movieToRow,
        fromRow: movieFromRow,
        nameOf: (item) => item.name,
        progress: send,
      ),
    );

Future<CatalogIndex<model.Series>> _runSeries(
  String url,
  SendPort send,
  String? cacheFile,
  Duration maxAge,
) =>
    Isolate.run(
      () => loadOrBuildIndex<model.Series>(
        cacheFile: cacheFile,
        maxAge: maxAge,
        build: () => buildSeriesIndex(url, progress: send),
        toRow: seriesToRow,
        fromRow: seriesFromRow,
        nameOf: (item) => item.name,
        progress: send,
      ),
    );

Future<CatalogIndex<model.Channel>> _runChannels(
  String url,
  SendPort send,
  String? cacheFile,
  Duration maxAge,
) =>
    Isolate.run(
      () => loadOrBuildIndex<model.Channel>(
        cacheFile: cacheFile,
        maxAge: maxAge,
        build: () => buildChannelIndex(url, progress: send),
        toRow: channelToRow,
        fromRow: channelFromRow,
        nameOf: (item) => item.name,
        progress: send,
      ),
    );

List<String> channelToRow(model.Channel c) => [
      c.streamId,
      c.num,
      c.name,
      c.streamIcon,
      c.epgChannelId,
      c.categoryId,
      c.archiveDays.toString(),
    ];

model.Channel channelFromRow(
  List<dynamic> row,
  String Function(String) shared,
) =>
    model.Channel(
      streamId: row[0] as String,
      num: row[1] as String,
      name: row[2] as String,
      streamType: 'live',
      streamIcon: row[3] as String,
      epgChannelId: row[4] as String,
      categoryId: shared(row[5] as String),
      categoryName: '',
      archiveDays: int.tryParse(row[6] as String) ?? 0,
    );

List<String> movieToRow(model.VodItem m) => [
      m.streamId,
      m.name,
      m.streamIcon,
      m.rating,
      m.categoryId,
      m.categoryName,
      m.containerExtension,
    ];

model.VodItem movieFromRow(List<dynamic> row, String Function(String) shared) =>
    model.VodItem(
      streamId: row[0] as String,
      name: row[1] as String,
      streamIcon: row[2] as String,
      rating: shared(row[3] as String),
      categoryId: shared(row[4] as String),
      categoryName: shared(row[5] as String),
      containerExtension: shared(row[6] as String),
    );

List<String> seriesToRow(model.Series s) => [
      s.seriesId,
      s.name,
      s.cover,
      s.categoryId,
      s.categoryName,
      s.rating,
    ];

model.Series seriesFromRow(List<dynamic> row, String Function(String) shared) =>
    model.Series(
      seriesId: row[0] as String,
      name: row[1] as String,
      cover: row[2] as String,
      categoryId: shared(row[3] as String),
      categoryName: shared(row[4] as String),
      rating: shared(row[5] as String),
    );

/// The index from [cacheFile] when it is younger than [maxAge], else from
/// [build] (the download), which is then written to [cacheFile]. When the
/// download fails, an old file is better than no search at all.
///
/// The file is gzip, one line per item (a JSON array from [toRow]) after a
/// header line `{"v":1,"t":<ms>,"n":<count>}`: read line by line, never as
/// one big string.
Future<CatalogIndex<T>> loadOrBuildIndex<T>({
  required String? cacheFile,
  required Duration maxAge,
  required Future<CatalogIndex<T>> Function() build,
  required List<String> Function(T item) toRow,
  required T Function(List<dynamic> row, String Function(String) shared)
      fromRow,
  required String Function(T item) nameOf,
  SendPort? progress,
}) async {
  if (cacheFile == null) return build();

  final fresh = await _readIndexFile<T>(
    cacheFile,
    fromRow,
    nameOf,
    progress,
    maxAge: maxAge,
  );
  if (fresh != null) return fresh;

  final CatalogIndex<T> built;
  try {
    built = await build();
  } catch (_) {
    final old = await _readIndexFile<T>(cacheFile, fromRow, nameOf, progress);
    if (old != null) return old;
    rethrow;
  }
  if (built.length > 0) {
    try {
      await _writeIndexFile<T>(cacheFile, built, toRow);
    } catch (_) {
      // Storage full or read-only: the search still works, from memory.
    }
  }
  return built;
}

const int _indexFileVersion = 1;

Future<CatalogIndex<T>?> _readIndexFile<T>(
  String path,
  T Function(List<dynamic> row, String Function(String) shared) fromRow,
  String Function(T item) nameOf,
  SendPort? progress, {
  Duration? maxAge,
}) async {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    final strings = _Interner();
    final items = <T>[];
    DateTime? builtAt;
    int? expected;
    final lines = file
        .openRead()
        .transform(gzip.decoder)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.isEmpty) continue;
      if (builtAt == null) {
        final header = jsonDecode(line);
        if (header is! Map || header['v'] != _indexFileVersion) return null;
        builtAt = DateTime.fromMillisecondsSinceEpoch(header['t'] as int);
        expected = header['n'] as int;
        if (maxAge != null && DateTime.now().difference(builtAt) > maxAge) {
          return null;
        }
        continue;
      }
      items.add(fromRow(jsonDecode(line) as List<dynamic>, strings.of));
      if (items.length % 20000 == 0) progress?.send(items.length);
    }
    // A file cut short (app killed while writing) is not an index.
    if (builtAt == null || items.isEmpty || items.length != expected) {
      return null;
    }
    return CatalogIndex<T>(
      items,
      [for (final item in items) foldForSearch(nameOf(item))],
      builtAt: builtAt,
      fromDisk: true,
    );
  } catch (_) {
    return null;
  }
}

Future<void> _writeIndexFile<T>(
  String path,
  CatalogIndex<T> index,
  List<String> Function(T item) toRow,
) async {
  final file = File(path);
  file.parent.createSync(recursive: true);
  final temp = File('$path.tmp');
  final sink = temp.openWrite();
  final out = gzip.encoder.startChunkedConversion(_SinkAdapter(sink));
  void writeLine(Object value) =>
      out.add(utf8.encode('${jsonEncode(value)}\n'));
  writeLine({
    'v': _indexFileVersion,
    't': index.builtAt.millisecondsSinceEpoch,
    'n': index.length,
  });
  var written = 0;
  for (final item in index.items) {
    writeLine(toRow(item));
    // Let the file take what is ready instead of holding it all in memory.
    if (++written % 5000 == 0) await sink.flush();
  }
  out.close();
  await sink.flush();
  await sink.close();
  temp.renameSync(path);
}

class _SinkAdapter implements Sink<List<int>> {
  _SinkAdapter(this._sink);
  final IOSink _sink;

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void close() {}
}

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

/// Same for `get_live_streams` without a group: every channel, minus the
/// `#### … ####` rows some providers use as headings.
Future<CatalogIndex<model.Channel>> buildChannelIndex(
  String url, {
  SendPort? progress,
}) {
  final strings = _Interner();
  return _download(url, (map) {
    if (!map.containsKey('stream_id')) return null;
    final channel = model.Channel.fromJson(map);
    if (isSeparatorChannel(channel.name)) return null;
    return model.Channel(
      streamId: channel.streamId,
      num: channel.num,
      name: channel.name,
      streamType: 'live',
      streamIcon: channel.streamIcon,
      epgChannelId: channel.epgChannelId,
      categoryId: strings.of(channel.categoryId),
      categoryName: '',
      archiveDays: channel.archiveDays,
    );
  }, (item) => item.name, progress);
}

/// A heading row among the channels (`#### FRANCE ####`), not a channel.
bool isSeparatorChannel(String name) => _separator.hasMatch(name);

final RegExp _separator = RegExp(r'^\s*(#{2,}|={3,}|-{3,}|\*{3,})');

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
