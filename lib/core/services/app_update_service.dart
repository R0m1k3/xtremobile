import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// A release newer than the installed app.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.apkUrl,
    required this.sizeBytes,
    this.sha256,
  });

  /// `1.11.0` (the release tag without its `v`).
  final String version;
  final String apkUrl;
  final int sizeBytes;

  /// The fingerprint GitHub publishes for the APK (64 hex digits), null for
  /// a release that has none.
  final String? sha256;

  String get sizeLabel => '${(sizeBytes / (1024 * 1024)).round()} Mo';
}

/// Negative when [a] is older than [b], zero when equal, positive when newer.
/// `1.10.2` is newer than `1.9.12`; a build number (`+36`) or a `v` is
/// ignored, a missing part counts as zero.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first
      .split('.')
      .map((p) => int.tryParse(RegExp(r'^\d+').stringMatch(p) ?? '') ?? 0)
      .toList();
  final x = parts(a);
  final y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final diff = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (diff != 0) return diff;
  }
  return 0;
}

/// The update found in GitHub's answer for the latest release, or null when
/// the installed version is already that one (or the release has no APK).
///
/// A release may hold one APK per processor family
/// (`…-armeabi-v7a.apk`, `…-arm64-v8a.apk`) next to, or instead of, the one
/// for every device: the first of [abis] (the device's, best first) that has
/// its own APK wins, then the APK for every device. An APK made for another
/// processor is never chosen: it would not install.
AppUpdate? updateFromRelease(
  dynamic release,
  String installedVersion, {
  List<String> abis = const [],
}) {
  if (release is! Map) return null;
  final tag = release['tag_name']?.toString() ?? '';
  if (tag.isEmpty || compareVersions(tag, installedVersion) <= 0) return null;
  final assets = release['assets'];
  if (assets is! List) return null;
  const families = ['armeabi-v7a', 'arm64-v8a', 'x86_64', 'x86'];
  final byFamily = <String, AppUpdate>{};
  for (final asset in assets) {
    if (asset is! Map) continue;
    final name = asset['name']?.toString().toLowerCase() ?? '';
    final url = asset['browser_download_url']?.toString() ?? '';
    if (!name.endsWith('.apk') || !url.startsWith('https://')) continue;
    final family = families.firstWhere(name.contains, orElse: () => '');
    byFamily.putIfAbsent(
      family,
      () => AppUpdate(
        version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
        apkUrl: url,
        sizeBytes: int.tryParse(asset['size']?.toString() ?? '') ?? 0,
        sha256: _sha256Of(asset['digest']),
      ),
    );
  }
  for (final abi in abis) {
    final own = byFamily[abi.toLowerCase()];
    if (own != null) return own;
  }
  return byFamily[''];
}

/// `sha256:<64 hex>` as GitHub writes it, else null.
String? _sha256Of(dynamic digest) {
  final m = RegExp(r'^sha256:([0-9a-f]{64})$')
      .firstMatch(digest?.toString().toLowerCase() ?? '');
  return m?[1];
}

/// The downloaded APK is not the file of the release (cut short, altered).
class UpdateCorruptedException implements Exception {
  const UpdateCorruptedException();
  @override
  String toString() => 'UpdateCorruptedException';
}

/// The SHA-256 of [file], read in pieces (an APK is tens of MB).
Future<String> sha256OfFile(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// Finds, downloads and installs the app's own updates from its GitHub
/// releases (every merge on main publishes `v<version>` with a signed APK),
/// so a TV no longer needs a downloader app and a typed URL.
class AppUpdateService {
  AppUpdateService({Dio? dio}) : _dio = dio ?? Dio();

  static const String latestReleaseUrl =
      'https://api.github.com/repos/R0m1k3/xtremobile/releases/latest';

  static const MethodChannel _channel = MethodChannel('xtremflow/update');

  final Dio _dio;

  /// Only Android can install an APK; elsewhere the update is only announced.
  static bool get canInstallHere => Platform.isAndroid;

  /// Null when up to date, or when GitHub cannot be reached: being offline
  /// is not an error worth showing.
  Future<AppUpdate?> check(String installedVersion) async {
    try {
      final response = await _dio.get<dynamic>(
        latestReleaseUrl,
        options: Options(
          headers: {'Accept': 'application/vnd.github+json'},
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      return updateFromRelease(
        response.data,
        installedVersion,
        abis: await _deviceAbis(),
      );
    } catch (_) {
      return null;
    }
  }

  /// The processor families this device runs, best first; empty when unknown.
  static Future<List<String>> _deviceAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      return (await DeviceInfoPlugin().androidInfo).supportedAbis;
    } catch (_) {
      return const [];
    }
  }

  /// Downloads the APK into the cache folder the system installer may read
  /// (see `res/xml/update_paths.xml`). [onProgress] gets 0.0 → 1.0.
  ///
  /// Throws [UpdateCorruptedException] when the file does not have the
  /// fingerprint of the release: it is deleted, never handed to the installer.
  Future<File> download(
    AppUpdate update, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final cache = await getTemporaryDirectory();
    final folder = Directory('${cache.path}/updates');
    // One update at a time: older downloads are only wasted storage.
    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);

    final file = File('${folder.path}/xtremobile-${update.version}.apk');
    await _dio.download(
      update.apkUrl,
      file.path,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: const Duration(minutes: 10)),
      onReceiveProgress: (received, total) {
        final size = total > 0 ? total : update.sizeBytes;
        if (size > 0) onProgress?.call((received / size).clamp(0.0, 1.0));
      },
    );
    await checkDownloaded(file, update);
    return file;
  }

  /// Deletes [file] and throws when it is not the APK of [update].
  static Future<void> checkDownloaded(File file, AppUpdate update) async {
    final expected = update.sha256;
    if (expected == null || await sha256OfFile(file) == expected) return;
    await file.delete();
    throw const UpdateCorruptedException();
  }

  /// Whether the system lets this app start an installation.
  Future<bool> canInstall() async {
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system screen that allows it; false when the device has none.
  Future<bool> openInstallSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openInstallSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Hands [apk] to the system installer, which asks the user to confirm.
  Future<void> install(File apk) =>
      _channel.invokeMethod<bool>('install', {'path': apk.path});
}
