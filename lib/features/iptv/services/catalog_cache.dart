import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// A list of the catalogue (groups, the channels or films of one group) as
/// the provider sent it, kept on disk.
class CachedList {
  CachedList(this.items, this.savedAt);

  final List<dynamic> items;
  final DateTime savedAt;

  Duration get age => DateTime.now().difference(savedAt);
}

/// Disk copy of the provider's catalogue, one small JSON file per list, so
/// the app shows the groups and their content at once when it opens instead
/// of downloading them again. One folder per playlist.
///
/// The folder name carries the format version: change [_folder] whenever
/// what is written changes, never reuse a folder for another content.
class CatalogCache {
  CatalogCache(String root, String playlistKey)
      : directory = Directory('$root/$_folder/${_hash(playlistKey)}');

  static const String _folder = 'catalog_v1';

  /// Lists bigger than this are not written (a provider's whole film list is
  /// 190 000 entries: the search index has its own compact file).
  static const int maxItems = 20000;

  /// Above this size a file is decoded in a background isolate.
  static const int _inlineBytes = 200 * 1024;

  final Directory directory;

  File fileFor(String name) => File(
      '${directory.path}/${name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}');

  Future<CachedList?> read(String key) async {
    try {
      final file = fileFor('$key.json');
      if (!await file.exists()) return null;
      final decoded = await file.length() > _inlineBytes
          ? await _decodeInBackground(file.path)
          : _decodeFile(file.path);
      if (decoded is! Map) return null;
      final items = decoded['d'];
      final savedAt = decoded['t'];
      if (items is! List || savedAt is! int || items.isEmpty) return null;
      return CachedList(
        items,
        DateTime.fromMillisecondsSinceEpoch(savedAt),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, List<dynamic> items) async {
    if (items.isEmpty || items.length > maxItems) return;
    try {
      final path = fileFor('$key.json').path;
      final savedAt = DateTime.now().millisecondsSinceEpoch;
      if (items.length > 500) {
        await _encodeInBackground(path, savedAt, items);
      } else {
        _encodeFile(path, savedAt, items);
      }
    } catch (_) {
      // A cache that cannot be written is only a slower next start.
    }
  }

  /// Deletes this playlist's files whose name starts with [prefix] (all of
  /// them when empty).
  Future<void> clear({String prefix = ''}) async {
    try {
      if (!await directory.exists()) return;
      await for (final entry in directory.list()) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (name.startsWith(prefix)) {
          try {
            await entry.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Removes what has not been written for [olderThan] in every playlist's
  /// folder, so a deleted playlist or a group never opened again does not
  /// stay on a TV's small storage.
  static Future<void> prune(
    String root, {
    Duration olderThan = const Duration(days: 14),
  }) async {
    try {
      final base = Directory('$root/$_folder');
      if (!await base.exists()) return;
      final limit = DateTime.now().subtract(olderThan);
      await for (final entry in base.list(recursive: true)) {
        if (entry is! File) continue;
        try {
          if ((await entry.lastModified()).isBefore(limit)) {
            await entry.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
  }
}

// Kept at top level so the closures sent to the isolate capture their
// arguments only (see catalog_search.dart).
Future<dynamic> _decodeInBackground(String path) =>
    Isolate.run(() => _decodeFile(path));

Future<void> _encodeInBackground(
  String path,
  int savedAt,
  List<dynamic> items,
) =>
    Isolate.run(() => _encodeFile(path, savedAt, items));

dynamic _decodeFile(String path) => jsonDecode(File(path).readAsStringSync());

void _encodeFile(String path, int savedAt, List<dynamic> items) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  final temp = File('$path.tmp');
  temp.writeAsStringSync(jsonEncode({'t': savedAt, 'd': items}));
  temp.renameSync(path);
}

/// FNV-1a, stable between runs (unlike `String.hashCode` in principle).
String _hash(String text) {
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(text)) {
    hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
