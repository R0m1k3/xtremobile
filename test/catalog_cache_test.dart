import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/iptv_models.dart';
import 'package:xtremobile/features/iptv/services/catalog_cache.dart';
import 'package:xtremobile/features/iptv/services/catalog_search.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('catalog_cache'));
  tearDown(() => temp.deleteSync(recursive: true));

  group('CatalogCache', () {
    test('a written list is read back with its date', () async {
      final cache = CatalogCache(temp.path, 'http://host|user');
      await cache.write('get_live_categories', [
        {'category_id': '1', 'category_name': 'FR| GÉNÉRALISTES'},
      ]);

      final read = await cache.read('get_live_categories');
      expect(read, isNotNull);
      expect(read!.items.single['category_name'], 'FR| GÉNÉRALISTES');
      expect(read.age, lessThan(const Duration(seconds: 5)));
    });

    test('big lists go through the background isolate', () async {
      final cache = CatalogCache(temp.path, 'p');
      final items = [
        for (var i = 0; i < 6000; i++)
          {
            'stream_id': i,
            'name': 'Film numéro $i',
            'stream_icon': 'http://x/$i.jpg'
          },
      ];
      await cache.write('get_vod_streams.12', items);
      final read = await cache.read('get_vod_streams.12');
      expect(read!.items.length, 6000);
      expect(read.items.last['name'], 'Film numéro 5999');
    });

    test('nothing, an empty list or a huge list is not kept', () async {
      final cache = CatalogCache(temp.path, 'p');
      expect(await cache.read('missing'), isNull);
      await cache.write('empty', []);
      expect(await cache.read('empty'), isNull);
      await cache.write('huge', List.filled(CatalogCache.maxItems + 1, 1));
      expect(await cache.read('huge'), isNull);
    });

    test('a damaged file is ignored', () async {
      final cache = CatalogCache(temp.path, 'p');
      await cache.write('k', [1]);
      cache.fileFor('k.json').writeAsStringSync('{"t": 1, "d": [');
      expect(await cache.read('k'), isNull);
    });

    test('playlists do not share files, clear takes a prefix', () async {
      final a = CatalogCache(temp.path, 'a');
      final b = CatalogCache(temp.path, 'b');
      await a.write('get_live_streams.1', [1]);
      await a.write('get_vod_streams.1', [2]);
      expect(await b.read('get_live_streams.1'), isNull);

      await a.clear(prefix: 'get_live');
      expect(await a.read('get_live_streams.1'), isNull);
      expect(await a.read('get_vod_streams.1'), isNotNull);
    });

    test('prune removes what was not written for a long time', () async {
      final cache = CatalogCache(temp.path, 'p');
      await cache.write('old', [1]);
      await cache.write('recent', [1]);
      cache.fileFor('old.json').setLastModifiedSync(
            DateTime.now().subtract(const Duration(days: 20)),
          );
      await CatalogCache.prune(temp.path);
      expect(await cache.read('old'), isNull);
      expect(await cache.read('recent'), isNotNull);
    });
  });

  group('search index file', () {
    CatalogIndex<VodItem> sample(int count) {
      final items = [
        for (var i = 0; i < count; i++)
          VodItem(
            streamId: '$i',
            name: i == 7 ? 'L\'Odyssée' : 'Film $i',
            streamIcon: 'http://x/$i.jpg',
            rating: '7.5',
            categoryId: '3',
            categoryName: 'FR - ACTION',
            containerExtension: 'mkv',
          ),
      ];
      return CatalogIndex(
          items, [for (final m in items) foldForSearch(m.name)]);
    }

    Future<CatalogIndex<VodItem>> load(
      String path,
      Future<CatalogIndex<VodItem>> Function() build, {
      Duration maxAge = const Duration(hours: 24),
    }) =>
        loadOrBuildIndex<VodItem>(
          cacheFile: path,
          maxAge: maxAge,
          build: build,
          toRow: movieToRow,
          fromRow: movieFromRow,
          nameOf: (m) => m.name,
        );

    test('built once, then read from the file', () async {
      final path = '${temp.path}/index_movies.gz';
      var builds = 0;
      Future<CatalogIndex<VodItem>> build() async {
        builds++;
        return sample(12000);
      }

      final first = await load(path, build);
      expect(first.fromDisk, isFalse);

      final second = await load(path, build);
      expect(builds, 1);
      expect(second.fromDisk, isTrue);
      expect(second.length, 12000);
      final hits = await second.search('odyssee');
      expect(hits.single.streamId, '7');
      expect(hits.single.containerExtension, 'mkv');
      expect(hits.single.streamIcon, 'http://x/7.jpg');
    });

    test('an old file is rebuilt', () async {
      final path = '${temp.path}/index_movies.gz';
      var builds = 0;
      Future<CatalogIndex<VodItem>> build() async {
        builds++;
        return sample(3);
      }

      await load(path, build);
      await load(path, build, maxAge: Duration.zero);
      expect(builds, 2);
    });

    test('an old file is used when the download fails', () async {
      final path = '${temp.path}/index_movies.gz';
      await load(path, () async => sample(3));
      final index = await load(
        path,
        () async => throw const HttpException('down'),
        maxAge: Duration.zero,
      );
      expect(index.length, 3);
      expect(index.fromDisk, isTrue);
    });

    test('a file cut short is not an index', () async {
      final path = '${temp.path}/index_movies.gz';
      await load(path, () async => sample(2000));
      final bytes = File(path).readAsBytesSync();
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      var builds = 0;
      final index = await load(path, () async {
        builds++;
        return sample(5);
      });
      expect(builds, 1);
      expect(index.length, 5);
    });
  });
}
