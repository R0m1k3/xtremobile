import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:xtremobile/core/models/vod_info.dart';
import 'package:xtremobile/features/iptv/widgets/mobile_resume_tab.dart';
import 'package:xtremobile/mobile/providers/library_providers.dart';

void main() {
  late Directory temp;
  late Box<dynamic> box;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('library');
    Hive.init(temp.path);
    box = await Hive.openBox<dynamic>('library_test');
  });
  tearDown(() async {
    // The notifier does not wait for its writes: let them land first.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await Hive.deleteFromDisk();
    temp.deleteSync(recursive: true);
  });

  LibraryItem film(String id, {String playlist = 'p'}) => LibraryItem(
        kind: LibraryItem.movie,
        id: id,
        name: 'Film $id',
        playlistId: playlist,
      );

  test('Ma liste: added, kept after a restart, removed', () {
    var library = LibraryNotifier(box: box);
    expect(library.toggleMyList(film('1')), isTrue);
    expect(library.state.inMyList('p', LibraryItem.movie, '1'), isTrue);
    expect(library.state.inMyList('other', LibraryItem.movie, '1'), isFalse);

    library = LibraryNotifier(box: box);
    expect(library.state.myListOf('p').single.name, 'Film 1');
    expect(library.toggleMyList(film('1')), isFalse);
    expect(LibraryNotifier(box: box).state.myList, isEmpty);
  });

  test('in progress: only what still has a position, most recent first',
      () async {
    final library = LibraryNotifier(box: box);
    library.noteStarted('1', film('1'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    library.noteStarted('2', film('2'));
    library.noteStarted('3', film('3', playlist: 'other'));
    library.noteDuration('2', 6000);

    final list = library.state.inProgressOf('p', {'1': 120, '2': 600, '3': 50});
    expect(list.map((e) => e.key), ['2', '1']);
    expect(list.first.value.durationSeconds, 6000);
    // Watched to the end: the position is gone, so is the entry.
    expect(library.state.inProgressOf('p', {'2': 600}).single.key, '2');

    // Restarting keeps the known length.
    library.noteStarted('2', film('2'));
    expect(library.state.started['2']!.durationSeconds, 6000);
  });

  test('started and channels are capped, a channel is not listed twice', () {
    final library = LibraryNotifier(box: box);
    for (var i = 0; i < LibraryNotifier.maxStarted + 5; i++) {
      library.noteStarted('$i', film('$i'));
    }
    expect(library.state.started.length, LibraryNotifier.maxStarted);
    expect(library.state.started.containsKey('0'), isFalse);

    LibraryItem channel(String id) => LibraryItem(
          kind: LibraryItem.channel,
          id: id,
          name: 'Chaîne $id',
          playlistId: 'p',
        );
    for (var i = 0; i < 20; i++) {
      library.noteChannel(channel('$i'));
    }
    library.noteChannel(channel('15'));
    final channels = library.state.channelsOf('p');
    expect(channels.length, LibraryNotifier.maxChannels);
    expect(channels.first.id, '15');
    expect(channels.where((c) => c.id == '15').length, 1);
  });

  test('captions of what is in progress', () {
    const episode = LibraryItem(
      kind: LibraryItem.episode,
      id: '9',
      name: 'x',
      playlistId: 'p',
      season: 2,
      episodeNum: 5,
      durationSeconds: 2700,
    );
    expect(inProgressCaption(episode, 2000), 'S2 E5 · 12 min');
    expect(
      inProgressCaption(film('1').copyWith(durationSeconds: 7200), 600),
      'reste 1 h 50',
    );
    expect(inProgressCaption(film('1'), 2052), 'à 34:12');
  });

  group('VodInfo', () {
    test('reads the usual answer', () {
      final info = VodInfo.fromJson({
        'info': {
          'plot': ' Un résumé. ',
          'cast': 'A, B',
          'director': 'C',
          'genre': 'Drame',
          'releasedate': '2019-10-02',
          'duration_secs': 6720,
          'rating': '7.4',
          'youtube_trailer': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          'backdrop_path': ['https://x/b.jpg'],
        },
        'movie_data': {'container_extension': 'mkv'},
      });
      expect(info.plot, 'Un résumé.');
      expect(info.year, '2019');
      expect(info.durationLabel, '1 h 52');
      expect(info.trailerId, 'dQw4w9WgXcQ');
      expect(info.backdrop, 'https://x/b.jpg');
      expect(info.containerExtension, 'mkv');
    });

    test('survives odd or missing fields', () {
      final info = VodInfo.fromJson({
        'info': {
          'plot': null,
          'cast': [],
          'duration': '01:52:10',
          'youtube_trailer': 'dQw4w9WgXcQ',
          'backdrop_path': '',
        },
      });
      expect(info.plot, '');
      expect(info.cast, '');
      expect(info.durationSeconds, 6730);
      expect(info.trailerId, 'dQw4w9WgXcQ');
      expect(
          VodInfo.fromJson({
            'info': {'duration': '112 min'}
          }).durationLabel,
          '1 h 52');
      expect(VodInfo.youtubeId('not a video'), '');
    });
  });
}
