import 'dart:convert';

import 'package:hive/hive.dart';

import 'package:xtremobile/core/models/playlist_config.dart';

/// Favourites, lists, history and settings of this device, as one JSON
/// document: kept as a file, or sent to another device on the Wi-Fi.
///
/// Never the IPTV passwords: a playlist is only described (name, server,
/// user) so the other device can find its own copy of it.
abstract final class BackupService {
  static const String app = 'xtremflow';
  static const int version = 1;

  static const String settingsBox = 'mobile_settings';
  static const String historyBox = 'mobile_watch_history';
  static const String favoritesBox = 'mobile_favorites';
  static const String groupsBox = 'mobile_favorite_categories';
  static const String libraryBox = 'library_v1';

  static const List<String> boxes = [
    settingsBox,
    historyBox,
    favoritesBox,
    groupsBox,
    libraryBox,
  ];

  /// Settings that belong to this device only.
  static const Set<String> _deviceOnly = {
    'updateLaterVersion',
    'nativeLiveVideo',
    // NorthLive is unlocked with its code on each device.
    'northliveEnabled',
  };

  /// The backup of every box of [boxes].
  static Future<Map<String, dynamic>> build(
    List<PlaylistConfig> playlists,
  ) async {
    final out = <String, dynamic>{};
    for (final name in boxes) {
      final box = await Hive.openBox<dynamic>(name);
      out[name] = {
        for (final key in box.keys)
          if (!(name == settingsBox && _deviceOnly.contains(key)))
            key.toString(): _plain(box.get(key)),
      };
    }
    return {
      'app': app,
      'v': version,
      'at': DateTime.now().toIso8601String(),
      'playlists': [
        for (final p in playlists)
          {'id': p.id, 'name': p.name, 'dns': p.dns, 'username': p.username},
      ],
      'boxes': out,
    };
  }

  /// [text] read as a backup, or null when it is not one of ours.
  static Map<String, dynamic>? parse(String text) {
    try {
      final data = jsonDecode(text);
      if (data is Map<String, dynamic> &&
          data['app'] == app &&
          data['boxes'] is Map) {
        return data;
      }
    } catch (_) {}
    return null;
  }

  /// Hive values made JSON-friendly (Hive gives `Map<dynamic, dynamic>`).
  static Object? _plain(Object? value) {
    if (value is Map) {
      return {for (final e in value.entries) e.key.toString(): _plain(e.value)};
    }
    if (value is Iterable) return [for (final v in value) _plain(v)];
    if (value == null || value is num || value is bool || value is String) {
      return value;
    }
    // Anything else (a date, a stored object) as text rather than a backup
    // that cannot be written.
    return value.toString();
  }

  /// Source playlist id → local playlist id: same server and user, else
  /// same name, else the only playlist on both sides.
  static Map<String, String> mapPlaylists(
    List<dynamic> source,
    List<PlaylistConfig> local,
  ) {
    String server(String dns) =>
        dns.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
    final out = <String, String>{};
    for (final raw in source.whereType<Map>()) {
      final id = raw['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final dns = server(raw['dns']?.toString() ?? '');
      final user = raw['username']?.toString().trim() ?? '';
      final name = raw['name']?.toString().trim() ?? '';
      PlaylistConfig? match;
      for (final p in local) {
        if (server(p.dns) == dns && p.username.trim() == user) match = p;
      }
      if (match == null) {
        for (final p in local) {
          if (p.name.trim() == name) match = p;
        }
      }
      if (match == null && source.length == 1 && local.length == 1) {
        match = local.first;
      }
      if (match != null) out[id] = match.id;
    }
    return out;
  }

  /// What [data] holds, for the confirmation.
  static BackupSummary summarize(Map<String, dynamic> data) {
    final boxes = data['boxes'] as Map;
    int count(String box, String key) {
      final value = (boxes[box] as Map?)?[key];
      return value is Map ? value.length : (value is List ? value.length : 0);
    }

    return BackupSummary(
      channels: count(favoritesBox, 'favorites'),
      groups: count(groupsBox, 'live'),
      myList: count(libraryBox, 'myList'),
      started: count(libraryBox, 'started'),
      settings: ((boxes[settingsBox] as Map?)?.length ?? 0) > 0,
    );
  }

  /// Adds [data] to this device: favourites, groups, « Ma liste » and
  /// watched marks are merged; positions and settings from [data] win.
  /// Entries of a playlist this device does not have are left out; the
  /// result counts them in [BackupSummary.skipped].
  static Future<BackupSummary> apply(
    Map<String, dynamic> data,
    List<PlaylistConfig> local,
  ) async {
    final boxes = data['boxes'] as Map;
    final ids = mapPlaylists(data['playlists'] as List? ?? const [], local);
    var skipped = 0;

    /// `playlistId:rest` with the local id, or null to leave it out.
    String? remap(String key) {
      final cut = key.indexOf(':');
      if (cut <= 0) return key;
      final id = ids[key.substring(0, cut)];
      if (id == null) {
        skipped++;
        return null;
      }
      return '$id${key.substring(cut)}';
    }

    Map<String, dynamic> section(String name) =>
        Map<String, dynamic>.from(boxes[name] as Map? ?? const {});

    // Settings: what was sent wins.
    final settings = await Hive.openBox<dynamic>(settingsBox);
    for (final e in section(settingsBox).entries) {
      if (!_deviceOnly.contains(e.key)) await settings.put(e.key, e.value);
    }

    // Channels: plain stream ids.
    final favorites = await Hive.openBox<dynamic>(favoritesBox);
    await favorites.put(
        'favorites',
        {
          ...(favorites.get('favorites') as List? ?? const []).cast<String>(),
          ...(section(favoritesBox)['favorites'] as List? ?? const [])
              .map((e) => e.toString()),
        }.toList());

    // Groups: `playlistId:categoryId`.
    final groups = await Hive.openBox<dynamic>(groupsBox);
    await groups.put(
        'live',
        {
          ...(groups.get('live') as List? ?? const []).cast<String>(),
          for (final key in (section(groupsBox)['live'] as List? ?? const []))
            if (remap(key.toString()) case final k?) k,
        }.toList());

    // History.
    final history = await Hive.openBox<dynamic>(historyBox);
    final sentHistory = section(historyBox);
    for (final key in const ['watchedMovies', 'watchedEpisodes']) {
      await history.put(
          key,
          {
            ...(history.get(key) as List? ?? const []).cast<String>(),
            ...(sentHistory[key] as List? ?? const []).map((e) => e.toString()),
          }.toList());
    }
    final positions = <String, int>{
      for (final e
          in (history.get('resumePositions') as Map? ?? const {}).entries)
        e.key.toString(): (e.value as num).toInt(),
      for (final e
          in (sentHistory['resumePositions'] as Map? ?? const {}).entries)
        if (e.value is num) e.key.toString(): (e.value as num).toInt(),
    };
    await history.put('resumePositions', positions);

    // Library: entries keyed `playlistId:kind:id`, items carry playlistId.
    final library = await Hive.openBox<dynamic>(libraryBox);
    final sentLibrary = section(libraryBox);
    Map<String, dynamic> item(Map raw, String playlistId) =>
        {...Map<String, dynamic>.from(raw), 'playlistId': playlistId};

    for (final key in const ['myList', 'started']) {
      final merged = <String, dynamic>{
        ...Map<String, dynamic>.from(library.get(key) as Map? ?? const {}),
      };
      final sent = sentLibrary[key] as Map? ?? const {};
      for (final e in sent.entries) {
        final raw = e.value;
        if (raw is! Map) continue;
        final id = ids[raw['playlistId']?.toString() ?? ''];
        if (id == null) {
          skipped++;
          continue;
        }
        // « started » is keyed by content id, « myList » by listKey.
        final newKey = key == 'myList' ? remap(e.key.toString()) : e.key;
        if (newKey == null) continue;
        merged[newKey.toString()] = item(raw, id);
      }
      await library.put(key, merged);
    }
    final channels = <Map<String, dynamic>>[];
    final seen = <String>{};
    void addChannel(Map raw, String playlistId) {
      final key = '$playlistId:${raw['id']}';
      if (seen.add(key)) channels.add(item(raw, playlistId));
    }

    for (final raw
        in (sentLibrary['channels'] as List? ?? const []).whereType<Map>()) {
      final id = ids[raw['playlistId']?.toString() ?? ''];
      if (id == null) {
        skipped++;
      } else {
        addChannel(raw, id);
      }
    }
    for (final raw
        in (library.get('channels') as List? ?? const []).whereType<Map>()) {
      addChannel(raw, raw['playlistId']?.toString() ?? '');
    }
    await library.put('channels', channels.take(12).toList());

    final summary = summarize(data);
    return BackupSummary(
      channels: summary.channels,
      groups: summary.groups,
      myList: summary.myList,
      started: summary.started,
      settings: summary.settings,
      skipped: skipped,
    );
  }
}

class BackupSummary {
  const BackupSummary({
    required this.channels,
    required this.groups,
    required this.myList,
    required this.started,
    required this.settings,
    this.skipped = 0,
  });

  final int channels;
  final int groups;
  final int myList;
  final int started;
  final bool settings;

  /// Entries of a playlist this device does not have.
  final int skipped;

  /// « 12 chaînes favorites, 3 groupes, 5 dans Ma liste, les réglages ».
  String describe() {
    String n(int count, String one, String many) =>
        '$count ${count > 1 ? many : one}';
    final parts = [
      if (channels > 0) n(channels, 'chaîne favorite', 'chaînes favorites'),
      if (groups > 0) n(groups, 'groupe épinglé', 'groupes épinglés'),
      if (myList > 0) '$myList dans Ma liste',
      if (started > 0)
        n(started, 'film ou épisode en cours', 'films ou épisodes en cours'),
      if (settings) 'les réglages',
    ];
    if (parts.isEmpty) return 'rien à reprendre';
    if (parts.length == 1) return parts.first;
    return '${parts.sublist(0, parts.length - 1).join(', ')} et ${parts.last}';
  }
}
