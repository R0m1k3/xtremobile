import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/playlist_config.dart';

/// Reads the key that encrypts the playlists; null when the device cannot
/// keep one. [create] makes it when none exists yet.
typedef PlaylistKeyLoader = Future<List<int>?> Function({required bool create});

class HiveService {
  /// The box of versions up to 1.18: playlists and their passwords in clear.
  static const String legacyBoxName = 'playlists';

  /// Same content, AES-256; its key lives in the Android Keystore / the iOS
  /// Keychain, out of reach of a copy of the app's files.
  static const String secureBoxName = 'playlists_secure';

  static const String _keyName = 'playlists_key';

  static bool _initialized = false;
  static late Box<PlaylistConfig> _playlists;

  static Future<void> init() async {
    if (_initialized) return;

    await Hive.initFlutter();
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(PlaylistConfigAdapter());
    }
    _playlists = await openPlaylists(Hive, _loadKey);
    _initialized = true;
  }

  /// Opens the encrypted box, moving the playlists of the old clear box into
  /// it once (the clear file is then deleted).
  ///
  /// A device whose secure storage does not work keeps the clear box: losing
  /// the playlists would be worse than keeping them as before.
  @visibleForTesting
  static Future<Box<PlaylistConfig>> openPlaylists(
    HiveInterface hive,
    PlaylistKeyLoader loadKey,
  ) async {
    final hasSecure = await hive.boxExists(secureBoxName);
    final hasLegacy = await hive.boxExists(legacyBoxName);

    List<int>? key;
    var storageDown = false;
    try {
      // Never make a new key while a box encrypted with a lost one exists.
      key = await loadKey(create: !hasSecure);
    } catch (e) {
      // A storage that fails today may answer tomorrow: touch nothing.
      storageDown = true;
      debugPrint('HiveService: secure storage unavailable: $e');
    }

    if (key == null) {
      if (hasSecure && !hasLegacy && !storageDown) {
        // The key is gone (app data restored without its keystore…): the box
        // cannot be read any more. Start again with a new key.
        await hive.deleteBoxFromDisk(secureBoxName);
        try {
          key = await loadKey(create: true);
        } catch (_) {}
      }
      if (key == null) return hive.openBox<PlaylistConfig>(legacyBoxName);
    }

    Box<PlaylistConfig> secure;
    try {
      secure = await hive.openBox<PlaylistConfig>(
        secureBoxName,
        encryptionCipher: HiveAesCipher(key),
      );
    } catch (e) {
      debugPrint('HiveService: encrypted box unreadable: $e');
      await hive.deleteBoxFromDisk(secureBoxName);
      secure = await hive.openBox<PlaylistConfig>(
        secureBoxName,
        encryptionCipher: HiveAesCipher(key),
      );
    }

    if (hasLegacy) {
      final legacy = await hive.openBox<PlaylistConfig>(legacyBoxName);
      for (final id in legacy.keys) {
        if (secure.containsKey(id)) continue;
        final p = legacy.get(id)!;
        // A Hive object belongs to one box: store a copy.
        await secure.put(id, p.copyWith());
      }
      await secure.flush();
      final moved = legacy.keys.every(secure.containsKey);
      if (moved) {
        await legacy.deleteFromDisk();
      } else {
        await legacy.close();
      }
    }
    return secure;
  }

  static Future<List<int>?> _loadKey({required bool create}) async {
    const storage = FlutterSecureStorage();
    final kept = await storage.read(key: _keyName);
    if (kept != null) {
      final key = base64Decode(kept);
      if (key.length == 32) return key;
    }
    if (!create) return null;
    final key = Hive.generateSecureKey();
    await storage.write(key: _keyName, value: base64Encode(key));
    // Trust the key only once it can be read back.
    final check = await storage.read(key: _keyName);
    return check == base64Encode(key) ? key : null;
  }

  /// Get playlists box
  static Box<PlaylistConfig> get playlistsBox => _playlists;

  /// Close all boxes (cleanup)
  static Future<void> dispose() async {
    await Hive.close();
    _initialized = false;
  }
}
