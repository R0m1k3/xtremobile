import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/services/app_update_service.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';

void main() {
  group('compareVersions', () {
    test('compares numbers, not text', () {
      expect(compareVersions('1.10.2', '1.9.12'), greaterThan(0));
      expect(compareVersions('1.9.12', '1.10.0'), lessThan(0));
      expect(compareVersions('2.0.0', '1.99.99'), greaterThan(0));
    });

    test('ignores v, build number and missing parts', () {
      expect(compareVersions('v1.10.2', '1.10.2+36'), 0);
      expect(compareVersions('1.11', '1.11.0'), 0);
      expect(compareVersions('V1.11.1', '1.11'), greaterThan(0));
    });
  });

  group('updateFromRelease', () {
    Map<String, dynamic> release(String tag, List<String> assets) => {
          'tag_name': tag,
          'assets': [
            for (final name in assets)
              {
                'name': name,
                'size': 62 * 1024 * 1024,
                'browser_download_url': 'https://github.com/x/y/$name',
              },
          ],
        };

    test('a newer release gives its APK, not the IPA', () {
      final update = updateFromRelease(
        release('v1.11.0', ['app-unsigned.ipa', 'xtremobile-v1.11.0.apk']),
        '1.10.3',
      );
      expect(update!.version, '1.11.0');
      expect(update.apkUrl, endsWith('xtremobile-v1.11.0.apk'));
      expect(update.sizeLabel, '62 Mo');
    });

    test('the fingerprint of the APK is read when GitHub gives one', () {
      Map<String, dynamic> withDigest(Object? digest) => {
            'tag_name': 'v2.0.0',
            'assets': [
              {
                'name': 'a.apk',
                'browser_download_url': 'https://example.test/a.apk',
                'size': 10,
                'digest': digest,
              },
            ],
          };
      final hex = 'AB' * 32;
      expect(updateFromRelease(withDigest('sha256:$hex'), '1.0.0')!.sha256,
          hex.toLowerCase());
      expect(updateFromRelease(withDigest(null), '1.0.0')!.sha256, isNull);
      expect(updateFromRelease(withDigest('md5:abcd'), '1.0.0')!.sha256, isNull);
    });

    test('a download that is not the file of the release is deleted',
        () async {
      final dir = Directory.systemTemp.createTempSync('update_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      // SHA-256 of the three bytes "abc".
      const abc =
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
      AppUpdate update(String? sha) => AppUpdate(
          version: '2.0.0', apkUrl: 'https://x', sizeBytes: 3, sha256: sha);

      final good = File('${dir.path}/good.apk')..writeAsStringSync('abc');
      expect(await sha256OfFile(good), abc);
      await AppUpdateService.checkDownloaded(good, update(abc));
      await AppUpdateService.checkDownloaded(good, update(null));
      expect(good.existsSync(), isTrue);

      final bad = File('${dir.path}/bad.apk')..writeAsStringSync('abd');
      await expectLater(
        AppUpdateService.checkDownloaded(bad, update(abc)),
        throwsA(isA<UpdateCorruptedException>()),
      );
      expect(bad.existsSync(), isFalse);
    });

    test('the APK of this processor wins, never the one of another', () {
      final split = release('v2.0.0', [
        'x-v2.0.0-arm64-v8a.apk',
        'x-v2.0.0-armeabi-v7a.apk',
        'x-v2.0.0.apk',
      ]);
      String? pick(dynamic r, List<String> abis) =>
          updateFromRelease(r, '1.0.0', abis: abis)?.apkUrl.split('/').last;

      // Fire TV: 32 bits only.
      expect(pick(split, ['armeabi-v7a']), 'x-v2.0.0-armeabi-v7a.apk');
      // A phone runs both: its first family.
      expect(pick(split, ['arm64-v8a', 'armeabi-v7a']),
          'x-v2.0.0-arm64-v8a.apk');
      // Unknown device: the APK for everyone.
      expect(pick(split, const []), 'x-v2.0.0.apk');

      final only64 = release('v2.0.0', ['x-v2.0.0-arm64-v8a.apk']);
      expect(pick(only64, ['armeabi-v7a']), isNull);
      expect(pick(only64, ['arm64-v8a']), 'x-v2.0.0-arm64-v8a.apk');
    });

    test('same or older release, no APK or a strange answer: nothing', () {
      expect(
          updateFromRelease(release('v1.10.3', ['a.apk']), '1.10.3'), isNull);
      expect(updateFromRelease(release('v1.9.0', ['a.apk']), '1.10.3'), isNull);
      expect(
          updateFromRelease(release('v1.11.0', ['a.ipa']), '1.10.3'), isNull);
      expect(updateFromRelease({'message': 'rate limit'}, '1.10.3'), isNull);
      expect(updateFromRelease('oops', '1.10.3'), isNull);
    });
  });

  group('AccountInfo', () {
    final now = DateTime(2026, 12, 4, 12);

    test('reads numbers sent as text', () {
      final end = DateTime(2027, 3, 12, 12);
      final info = AccountInfo.fromJson({
        'status': 'Active',
        'exp_date': '${end.millisecondsSinceEpoch ~/ 1000}',
        'is_trial': '0',
        'active_cons': '1',
        'max_connections': '2',
      });
      expect(info.statusLabel, 'Actif');
      expect(
        info.describe(now: now),
        'Expire le 12/03/2027 (dans 98 jours) · 1 connexion sur 2',
      );
    });

    test('no end date, expired, trial', () {
      expect(
        AccountInfo.fromJson({'status': 'Active', 'exp_date': null})
            .describe(now: now),
        'Sans date de fin',
      );
      final past = DateTime(2026, 11, 1).millisecondsSinceEpoch ~/ 1000;
      final expired =
          AccountInfo.fromJson({'status': 'Expired', 'exp_date': past});
      expect(expired.statusLabel, 'Expiré');
      expect(expired.describe(now: now), 'Expiré le 01/11/2026');
      expect(
        AccountInfo.fromJson({'status': 'Active', 'is_trial': 1}).statusLabel,
        'Essai',
      );
    });
  });
}
