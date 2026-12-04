import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';

/// A provider on localhost that counts what it is asked, and can go down.
class _Provider {
  late final HttpServer _server;
  final Map<String, int> calls = {};
  bool down = false;
  String groupName = 'FR| CINÉMA';

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) {
      final query = request.uri.queryParameters;
      final key = [query['action'], query['category_id']].nonNulls.join('.');
      calls[key] = (calls[key] ?? 0) + 1;
      if (down) {
        request.response.statusCode = 500;
        request.response.close();
        return;
      }
      final body = switch (query['action']) {
        'get_live_categories' => [
            {'category_id': '1', 'category_name': groupName},
          ],
        'get_live_streams' => [
            {'stream_id': 10, 'name': 'TF1', 'category_id': '1'},
            {'stream_id': 11, 'name': '#### SPORT ####', 'category_id': '1'},
            'not a channel',
          ],
        'get_vod_streams' => [
            {'stream_id': 20, 'name': 'Un film', 'category_id': '5'},
          ],
        _ => <Object>[],
      };
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
      request.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  late Directory temp;
  late _Provider provider;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('xtream_cache');
    provider = _Provider();
    await provider.start();
  });
  tearDown(() async {
    await provider.stop();
    temp.deleteSync(recursive: true);
  });

  Future<XtreamServiceMobile> open() async {
    final service = XtreamServiceMobile(temp.path);
    await service.setPlaylistAsync(
      PlaylistConfig(
        id: 'p',
        name: 'Test',
        dns: provider.url,
        username: 'u',
        password: 'p',
        createdAt: DateTime(2026),
      ),
    );
    return service;
  }

  /// Lets the write to disk (not awaited by the service) finish.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  test('a group is asked once, then comes from memory', () async {
    final service = await open();
    final first = await service.getLiveChannels('1');
    final second = await service.getLiveChannels('1');
    expect(first.map((c) => c.name), ['TF1']);
    expect(identical(first, second), isTrue);
    expect(provider.calls['get_live_streams.1'], 1);
    service.dispose();
  });

  test('after a restart the disk copy answers, not the provider', () async {
    var service = await open();
    await service.getLiveCategories();
    await service.getLiveChannels('1');
    await service.getMoviesByCategory('5');
    await settle();
    service.dispose();

    provider.down = true;
    service = await open();
    expect(
        (await service.getLiveCategories()).single.categoryName, 'FR| CINÉMA');
    expect((await service.getLiveChannels('1')).single.name, 'TF1');
    expect((await service.getMoviesByCategory('5')).single.name, 'Un film');
    expect(provider.calls['get_live_categories'], 1);
    expect(provider.calls['get_live_streams.1'], 1);
    expect(provider.calls['get_vod_streams.5'], 1);
    service.dispose();
  });

  test('« Actualiser » asks the provider again and keeps the new list',
      () async {
    final service = await open();
    await service.getLiveCategories();
    await settle();

    provider.groupName = 'FR| SÉRIES';
    service.clearCatalog('get_live');
    expect(
        (await service.getLiveCategories()).single.categoryName, 'FR| SÉRIES');
    expect(provider.calls['get_live_categories'], 2);
    service.dispose();
  });

  test('« Actualiser » while the provider is down keeps the previous list',
      () async {
    var service = await open();
    await service.getLiveChannels('1');
    await settle();

    provider.down = true;
    service.clearCatalog('get_live');
    expect((await service.getLiveChannels('1')).single.name, 'TF1');
    // Not taken for a fresh answer: the provider is asked again next time.
    await service.getLiveChannels('1');
    expect(provider.calls['get_live_streams.1'], 3);
    service.dispose();

    // Same after a restart, from the file.
    service = await open();
    service.clearCache();
    expect((await service.getLiveChannels('1')).single.name, 'TF1');
    service.dispose();
  });

  test('nothing is kept when the provider answers nothing', () async {
    provider.down = true;
    final service = await open();
    expect(await service.getLiveChannels('1'), isEmpty);
    provider.down = false;
    expect((await service.getLiveChannels('1')).single.name, 'TF1');
    service.dispose();
  });
}
