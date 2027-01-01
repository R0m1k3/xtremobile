import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/core/services/backup_service.dart';

PlaylistConfig playlist(String id, String name, String dns, String user) =>
    PlaylistConfig(
        id: id,
        name: name,
        dns: dns,
        username: user,
        password: 'secret',
        createdAt: DateTime(2026));

void main() {
  setUp(() async {
    await Hive.close();
    Hive.init(Directory.systemTemp.createTempSync('backup').path);
  });

  test('playlists match by server and user, then name, then the only one', () {
    final local = [
      playlist('L1', 'World', 'http://w8k.example/', 'mike'),
      playlist('L2', 'Autre', 'http://other', 'x'),
    ];
    final map = BackupService.mapPlaylists([
      {
        'id': 'S1',
        'name': 'Renamed',
        'dns': 'HTTP://w8k.example',
        'username': 'mike'
      },
      {'id': 'S2', 'name': 'Autre', 'dns': 'http://moved', 'username': 'y'},
      {'id': 'S3', 'name': 'Inconnu', 'dns': 'http://z', 'username': 'z'},
    ], local);
    expect(map, {'S1': 'L1', 'S2': 'L2'});
    expect(
      BackupService.mapPlaylists(
        [
          {'id': 'S', 'name': 'a', 'dns': 'b', 'username': 'c'}
        ],
        [playlist('L', 'd', 'e', 'f')],
      ),
      {'S': 'L'},
    );
  });

  test('a backup never holds the password', () async {
    final data =
        await BackupService.build([playlist('P', 'n', 'http://d', 'u')]);
    expect(jsonEncode(data).contains('secret'), isFalse);
    expect(BackupService.parse(jsonEncode(data)), isNotNull);
    expect(BackupService.parse('{"app":"autre"}'), isNull);
    expect(BackupService.parse('pas du json'), isNull);
  });

  test('apply merges into this device with its own playlist ids', () async {
    final favorites = await Hive.openBox<dynamic>(BackupService.favoritesBox);
    await favorites.put('favorites', ['1']);
    final settings = await Hive.openBox<dynamic>(BackupService.settingsBox);
    await settings.put('updateLaterVersion', '9.9.9');
    await settings.put('showClock', false);
    await settings.put('nativeLiveVideo', false);
    final backup = await BackupService.build([]);
    expect(jsonEncode(backup), isNot(contains('nativeLiveVideo')));

    final sent = {
      'app': 'xtremflow',
      'v': 1,
      'playlists': [
        {'id': 'S', 'name': 'World', 'dns': 'http://w8k', 'username': 'mike'},
        {'id': 'GONE', 'name': 'Old', 'dns': 'http://old', 'username': 'o'},
      ],
      'boxes': {
        'mobile_settings': {
          'showClock': true,
          'updateLaterVersion': '1.0.0',
          'nativeLiveVideo': true,
        },
        'mobile_favorites': {
          'favorites': ['1', '2']
        },
        'mobile_favorite_categories': {
          'live': ['S:10', 'GONE:11']
        },
        'mobile_watch_history': {
          'watchedMovies': ['m1'],
          'resumePositions': {'m2': 120},
        },
        'library_v1': {
          'myList': {
            'S:movie:m3': {
              'kind': 'movie',
              'id': 'm3',
              'name': 'Film',
              'playlistId': 'S'
            },
          },
          'started': {
            'm2': {
              'kind': 'movie',
              'id': 'm2',
              'name': 'Commencé',
              'playlistId': 'S'
            },
          },
          'channels': [
            {'kind': 'channel', 'id': 'c1', 'name': 'TF1', 'playlistId': 'S'},
            {'kind': 'channel', 'id': 'c9', 'name': 'X', 'playlistId': 'GONE'},
          ],
        },
      },
    };
    final summary = await BackupService.apply(
      jsonDecode(jsonEncode(sent)) as Map<String, dynamic>,
      [playlist('L', 'World', 'http://w8k', 'mike')],
    );

    expect((favorites.get('favorites') as List).toSet(), {'1', '2'});
    expect(settings.get('showClock'), isTrue);
    expect(settings.get('nativeLiveVideo'), isFalse);
    expect(settings.get('updateLaterVersion'), '9.9.9');
    final groups = await Hive.openBox<dynamic>(BackupService.groupsBox);
    expect(groups.get('live'), ['L:10']);
    final history = await Hive.openBox<dynamic>(BackupService.historyBox);
    expect(history.get('watchedMovies'), ['m1']);
    expect((history.get('resumePositions') as Map)['m2'], 120);
    final library = await Hive.openBox<dynamic>(BackupService.libraryBox);
    final myList = library.get('myList') as Map;
    expect(myList.keys, ['L:movie:m3']);
    expect((myList['L:movie:m3'] as Map)['playlistId'], 'L');
    expect(((library.get('started') as Map)['m2'] as Map)['playlistId'], 'L');
    expect([for (final c in library.get('channels') as List) (c as Map)['id']],
        ['c1']);
    expect(summary.skipped, 2);
    expect(summary.describe(),
        '2 chaînes favorites, 2 groupes épinglés, 1 dans Ma liste, 1 film ou épisode en cours et les réglages');
  });
}
