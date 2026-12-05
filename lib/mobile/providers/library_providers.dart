import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// A film, a series, an episode or a channel the user kept or started, with
/// what is needed to show it and play it again without the catalogue.
class LibraryItem {
  const LibraryItem({
    required this.kind,
    required this.id,
    required this.name,
    required this.playlistId,
    this.image = '',
    this.extension = '',
    this.rating = '',
    this.at = 0,
    this.durationSeconds = 0,
    this.seriesId = '',
    this.seriesName = '',
    this.season = 0,
    this.episodeNum = 0,
    this.categoryId = '',
  });

  static const String movie = 'movie';
  static const String series = 'series';
  static const String episode = 'episode';
  static const String channel = 'channel';

  final String kind;

  /// Stream id (film, episode, channel) or series id.
  final String id;
  final String name;
  final String playlistId;
  final String image;
  final String extension;
  final String rating;

  /// When it was added or last started, ms since 1970.
  final int at;
  final int durationSeconds;

  // Episodes only.
  final String seriesId;
  final String seriesName;
  final int season;
  final int episodeNum;

  // Channels only.
  final String categoryId;

  String get listKey => '$playlistId:$kind:$id';

  LibraryItem copyWith({int? at, int? durationSeconds}) => LibraryItem(
        kind: kind,
        id: id,
        name: name,
        playlistId: playlistId,
        image: image,
        extension: extension,
        rating: rating,
        at: at ?? this.at,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        seriesId: seriesId,
        seriesName: seriesName,
        season: season,
        episodeNum: episodeNum,
        categoryId: categoryId,
      );

  Map<String, dynamic> toMap() => {
        'kind': kind,
        'id': id,
        'name': name,
        'playlistId': playlistId,
        'image': image,
        'extension': extension,
        'rating': rating,
        'at': at,
        'duration': durationSeconds,
        'seriesId': seriesId,
        'seriesName': seriesName,
        'season': season,
        'episodeNum': episodeNum,
        'categoryId': categoryId,
      };

  static LibraryItem? fromMap(dynamic map) {
    if (map is! Map) return null;
    final kind = map['kind']?.toString() ?? '';
    final id = map['id']?.toString() ?? '';
    if (kind.isEmpty || id.isEmpty) return null;
    int number(String key) => int.tryParse(map[key]?.toString() ?? '') ?? 0;
    String text(String key) => map[key]?.toString() ?? '';
    return LibraryItem(
      kind: kind,
      id: id,
      name: text('name'),
      playlistId: text('playlistId'),
      image: text('image'),
      extension: text('extension'),
      rating: text('rating'),
      at: number('at'),
      durationSeconds: number('duration'),
      seriesId: text('seriesId'),
      seriesName: text('seriesName'),
      season: number('season'),
      episodeNum: number('episodeNum'),
      categoryId: text('categoryId'),
    );
  }
}

class LibraryState {
  const LibraryState({
    this.myList = const {},
    this.started = const {},
    this.channels = const [],
  });

  /// « Ma liste », by [LibraryItem.listKey].
  final Map<String, LibraryItem> myList;

  /// Films and episodes that were opened, by the content id the watch
  /// history uses for resume positions (stream id, or series:season:episode).
  final Map<String, LibraryItem> started;

  /// Last channels watched, most recent first.
  final List<LibraryItem> channels;

  bool inMyList(String playlistId, String kind, String id) =>
      myList.containsKey('$playlistId:$kind:$id');

  List<LibraryItem> myListOf(String playlistId) =>
      myList.values.where((item) => item.playlistId == playlistId).toList()
        ..sort((a, b) => b.at.compareTo(a.at));

  List<LibraryItem> channelsOf(String playlistId) =>
      channels.where((item) => item.playlistId == playlistId).toList();

  /// What is in progress, most recent first: started items that still have
  /// a resume position ([positions], from the watch history: a film watched
  /// to the end loses its position and leaves this list by itself).
  List<MapEntry<String, LibraryItem>> inProgressOf(
    String playlistId,
    Map<String, int> positions,
  ) =>
      started.entries
          .where(
            (e) =>
                e.value.playlistId == playlistId && (positions[e.key] ?? 0) > 0,
          )
          .toList()
        ..sort((a, b) => b.value.at.compareTo(a.value.at));
}

class LibraryNotifier extends StateNotifier<LibraryState> {
  LibraryNotifier({Box<dynamic>? box}) : super(const LibraryState()) {
    if (box != null) {
      _box = box;
      _read();
    } else {
      _open();
    }
  }

  static const String boxName = 'library_v1';
  static const int maxStarted = 40;
  static const int maxChannels = 12;

  Box<dynamic>? _box;

  Future<void> _open() async {
    _box = await Hive.openBox<dynamic>(boxName);
    if (mounted) _read();
  }

  void _read() {
    Map<String, LibraryItem> items(dynamic raw) {
      final out = <String, LibraryItem>{};
      if (raw is Map) {
        raw.forEach((key, value) {
          final item = LibraryItem.fromMap(value);
          if (item != null) out[key.toString()] = item;
        });
      }
      return out;
    }

    final rawChannels = _box?.get('channels');
    state = LibraryState(
      myList: items(_box?.get('myList')),
      started: items(_box?.get('started')),
      channels: [
        if (rawChannels is List)
          for (final raw in rawChannels)
            if (LibraryItem.fromMap(raw) case final item?) item,
      ],
    );
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> _maps(Map<String, LibraryItem> items) =>
      {for (final e in items.entries) e.key: e.value.toMap()};

  /// Adds [item] to « Ma liste », or removes it. Returns true when added.
  bool toggleMyList(LibraryItem item) {
    final list = {...state.myList};
    final added = list.remove(item.listKey) == null;
    if (added) list[item.listKey] = item.copyWith(at: _now());
    state = LibraryState(
      myList: list,
      started: state.started,
      channels: state.channels,
    );
    _box?.put('myList', _maps(list));
    return added;
  }

  /// A film or an episode starts playing.
  void noteStarted(String contentId, LibraryItem item) {
    final previous = state.started[contentId];
    final started = {...state.started}..remove(contentId);
    started[contentId] = item.copyWith(
      at: _now(),
      durationSeconds: item.durationSeconds > 0
          ? item.durationSeconds
          : previous?.durationSeconds,
    );
    // Oldest out (insertion order = age, a restarted item is re-inserted).
    while (started.length > maxStarted) {
      started.remove(started.keys.first);
    }
    state = LibraryState(
      myList: state.myList,
      started: started,
      channels: state.channels,
    );
    _box?.put('started', _maps(started));
  }

  /// Its length, known once the player has read the file.
  void noteDuration(String contentId, int seconds) {
    final item = state.started[contentId];
    if (item == null || seconds <= 0 || item.durationSeconds == seconds) return;
    final started = {
      ...state.started,
      contentId: item.copyWith(durationSeconds: seconds),
    };
    state = LibraryState(
      myList: state.myList,
      started: started,
      channels: state.channels,
    );
    _box?.put('started', _maps(started));
  }

  /// A channel is watched: first of the recent ones.
  void noteChannel(LibraryItem channel) {
    final channels = [
      channel.copyWith(at: _now()),
      ...state.channels.where((c) => c.listKey != channel.listKey),
    ].take(maxChannels).toList();
    state = LibraryState(
      myList: state.myList,
      started: state.started,
      channels: channels,
    );
    _box?.put('channels', [for (final c in channels) c.toMap()]);
  }
}

final libraryProvider =
    StateNotifierProvider<LibraryNotifier, LibraryState>((ref) {
  return LibraryNotifier();
});
