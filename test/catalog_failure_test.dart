import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/playlist_config.dart';
import 'package:xtremobile/features/iptv/services/catalog_failure.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';

void main() {
  late Directory temp;
  late HttpServer server;
  late XtreamServiceMobile service;
  var status = 200;
  var body = '[]';
  var type = ContentType.json;

  Future<XtreamServiceMobile> open(String dns) async {
    final service = XtreamServiceMobile(temp.path);
    await service.setPlaylistAsync(
      PlaylistConfig(
        id: 'p',
        name: 'Test',
        dns: dns,
        username: 'u',
        password: 'p',
        createdAt: DateTime(2026),
      ),
    );
    return service;
  }

  setUp(() async {
    status = 200;
    body = '[]';
    type = ContentType.json;
    temp = Directory.systemTemp.createTempSync('catalog_failure');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.statusCode = status;
      request.response.headers.contentType = type;
      request.response.write(body);
      request.response.close();
    });
    service = await open('http://127.0.0.1:${server.port}');
  });
  tearDown(() async {
    service.dispose();
    await server.close(force: true);
    temp.deleteSync(recursive: true);
  });

  Future<CatalogFailure?> groups() async {
    expect(await service.getLiveCategories(), isEmpty);
    return service.failureOf('get_live_categories');
  }

  test('404 with auth 0 is a refusal, not a missing page', () async {
    status = 404;
    body = '{"user_info":{"auth":0}}';
    expect(await groups(), CatalogFailure.refused);
  });

  test('200 with auth 0 is a refusal', () async {
    body = '{"user_info":{"auth":0}}';
    expect(await groups(), CatalogFailure.refused);
  });

  test('auth 0 sent as text is still a refusal', () async {
    type = ContentType.html;
    body = '{"user_info": {"auth": "0"}}';
    expect(await groups(), CatalogFailure.refused);
  });

  test('401 and 403 are refusals', () async {
    type = ContentType.html;
    for (final code in [401, 403]) {
      status = code;
      body = 'no';
      expect(await groups(), CatalogFailure.refused, reason: '$code');
    }
  });

  test('429 is too many requests', () async {
    status = 429;
    body = '{"ok":false,"code":429}';
    expect(await groups(), CatalogFailure.rateLimited);
  });

  test('500 is a provider breakdown', () async {
    status = 500;
    expect(await groups(), CatalogFailure.serverError);
  });

  test('a web page instead of a list is unexpected', () async {
    type = ContentType.html;
    body = '<html>Site bloqué</html>';
    expect(await groups(), CatalogFailure.unexpected);
  });

  test('a closed port is an unreachable server', () async {
    await server.close(force: true);
    expect(await groups(), CatalogFailure.unreachable);
  });

  test('an unknown name is a server not found', () async {
    service.dispose();
    service = await open('http://serveur-inconnu.invalid');
    expect(await groups(), CatalogFailure.serverNotFound);
  });

  test('an empty list is not a failure', () async {
    expect(await groups(), isNull);
  });

  test('the reason goes away once the provider answers', () async {
    status = 500;
    expect(await groups(), CatalogFailure.serverError);
    status = 200;
    body = '[{"category_id":"1","category_name":"FR"}]';
    expect((await service.getLiveCategories()).single.categoryName, 'FR');
    expect(service.failureOf('get_live_categories'), isNull);
  });

  test('each group keeps its own reason', () async {
    status = 429;
    expect(await service.getLiveChannels('1'), isEmpty);
    expect(
        service.failureOf('get_live_streams', '1'), CatalogFailure.rateLimited);
    expect(service.failureOf('get_live_streams', '2'), isNull);
  });

  test('a refused subscription says so, and is not shown as an account',
      () async {
    body = '{"user_info":{"auth":0}}';
    expect(await service.getAccountInfo(), isNull);
    expect(service.accountFailure, CatalogFailure.refused);

    body = '{"user_info":{"auth":1,"status":"Active"}}';
    expect((await service.getAccountInfo())?.status, 'Active');
    expect(service.accountFailure, isNull);
  });
}
