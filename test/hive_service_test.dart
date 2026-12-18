import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:xtremobile/core/database/hive_service.dart';
import 'package:xtremobile/core/models/playlist_config.dart';

PlaylistConfig _playlist(String id) => PlaylistConfig(
      id: id,
      name: 'Liste $id',
      dns: 'http://example.test',
      username: 'user',
      password: 'motdepasse-$id',
      createdAt: DateTime(2026),
    );

void main() {
  late Directory dir;
  late HiveInterface hive;
  List<int>? stored;

  Future<List<int>?> loadKey({required bool create}) async {
    if (stored == null && create) stored = Hive.generateSecureKey();
    return stored;
  }

  Future<List<int>?> noKey({required bool create}) async => null;
  Future<List<int>?> broken({required bool create}) async =>
      throw Exception('keystore');

  setUpAll(() {
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(PlaylistConfigAdapter());
    }
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_service_test');
    hive = Hive..init(dir.path);
    stored = null;
  });

  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  bool fileHolds(String box, String text) {
    final file = File('${dir.path}/$box.hive');
    return file.existsSync() &&
        String.fromCharCodes(file.readAsBytesSync()).contains(text);
  }

  test('the playlists of the clear box move to the encrypted one', () async {
    final legacy = await hive.openBox<PlaylistConfig>(HiveService.legacyBoxName);
    await legacy.put('a', _playlist('a'));
    await legacy.put('b', _playlist('b'));
    await legacy.close();
    expect(fileHolds(HiveService.legacyBoxName, 'motdepasse-a'), isTrue);

    final box = await HiveService.openPlaylists(hive, loadKey);
    expect(box.name, HiveService.secureBoxName);
    expect(box.get('a')!.password, 'motdepasse-a');
    expect(box.get('b')!.username, 'user');
    await box.close();

    // No password readable on disk any more.
    expect(File('${dir.path}/${HiveService.legacyBoxName}.hive').existsSync(),
        isFalse);
    expect(fileHolds(HiveService.secureBoxName, 'motdepasse'), isFalse);

    // Next start: same key, same playlists.
    final again = await HiveService.openPlaylists(hive, loadKey);
    expect(again.length, 2);
    expect(again.get('b')!.password, 'motdepasse-b');
  });

  test('a new installation starts encrypted', () async {
    final box = await HiveService.openPlaylists(hive, loadKey);
    await box.put('a', _playlist('a'));
    await box.close();
    expect(fileHolds(HiveService.secureBoxName, 'motdepasse'), isFalse);
  });

  test('without secure storage the clear box keeps working', () async {
    final legacy = await hive.openBox<PlaylistConfig>(HiveService.legacyBoxName);
    await legacy.put('a', _playlist('a'));
    await legacy.close();

    final box = await HiveService.openPlaylists(hive, noKey);
    expect(box.name, HiveService.legacyBoxName);
    expect(box.get('a')!.password, 'motdepasse-a');
  });

  test('a storage that fails once does not erase the playlists', () async {
    final box = await HiveService.openPlaylists(hive, loadKey);
    await box.put('a', _playlist('a'));
    await box.close();

    final down = await HiveService.openPlaylists(hive, broken);
    expect(down.name, HiveService.legacyBoxName);
    await down.close();

    final back = await HiveService.openPlaylists(hive, loadKey);
    expect(back.get('a')!.password, 'motdepasse-a');
  });

  test('a lost key starts again empty instead of crashing', () async {
    final box = await HiveService.openPlaylists(hive, loadKey);
    await box.put('a', _playlist('a'));
    await box.close();

    stored = null; // The keystore was wiped.
    final fresh = await HiveService.openPlaylists(hive, loadKey);
    expect(fresh.name, HiveService.secureBoxName);
    expect(fresh.isEmpty, isTrue);
  });
}
