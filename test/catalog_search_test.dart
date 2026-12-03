import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/features/iptv/services/catalog_search.dart';

/// Serves [body] once per request on a loopback port.
Future<HttpServer> _serve(String body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) {
    request.response
      ..headers.contentType = ContentType.json
      ..write(body)
      ..close();
  });
  return server;
}

void main() {
  test('filterByName searches a loaded group the same way', () {
    final names = ['FR - Le Roi lion', "FR - L'Odyssée", 'EN - Lion King'];
    expect(filterByName(names, 'lion', (n) => n), [names[0], names[2]]);
    expect(filterByName(names, 'odyssee', (n) => n), [names[1]]);
    expect(filterByName(names, 'roi  LION', (n) => n), [names[0]]);
  });

  test('foldForSearch drops case, accents and extra spaces', () {
    expect(foldForSearch("  L'Odyssée   d’Été "), "l'odyssee d'ete");
  });

  test('movie index: every word must match, French groups first', () async {
    final server = await _serve(jsonEncode([
      {
        'stream_id': 1,
        'name': 'EN - The Odyssey (2026)',
        'stream_icon': 'http://x/1.jpg',
        'category_id': '9',
        'container_extension': 'mkv',
        'category_ids': [9],
      },
      {
        'stream_id': 2,
        'name': "4K-FR-HDR - L'Odyssée (2026)",
        'category_id': '3',
        'rating': '7.1',
      },
      {'stream_id': 3, 'name': 'FR - Le Roi lion', 'category_id': '3'},
    ]));
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}/player_api.php';

    // Built the way the app builds it: in another isolate.
    final index = await indexMoviesInBackground(url);
    expect(index.length, 3);
    expect(index.items[0].containerExtension, 'mkv');
    expect(index.items[1].containerExtension, 'mp4');

    final hits =
        await index.search('odyss', preferred: (m) => m.categoryId == '3');
    expect(hits.map((m) => m.streamId), ['2', '1']);
    expect((await index.search('ODYSSEE 2026')).single.streamId, '2');
    expect((await index.search('roi lion')).single.streamId, '3');
    expect(await index.search('lion roi zzz'), isEmpty);
    expect(await index.search('  '), isEmpty);
  });

  test('series index leaves the plot out', () async {
    final server = await _serve(jsonEncode([
      {
        'series_id': 7,
        'name': 'FR - Lupin',
        'cover': 'http://x/c.jpg',
        'plot': 'Un très long résumé',
        'category_id': '12',
      },
    ]));
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}/player_api.php';

    final index = await indexSeriesInBackground(url);
    final lupin = index.items.single;
    expect(lupin.seriesId, '7');
    expect(lupin.cover, 'http://x/c.jpg');
    expect(lupin.plot, '');
    expect((await index.search('lupin')).single.name, 'FR - Lupin');
  });

  test('an HTTP error is reported, not an empty catalogue', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => r.response
      ..statusCode = 511
      ..close());
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}/player_api.php';
    expect(
      indexMoviesInBackground(url),
      throwsA(isA<HttpException>()),
    );
  });
}
