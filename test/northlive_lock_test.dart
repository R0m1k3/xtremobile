import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';

void main() {
  test('NorthLive is hidden by default', () {
    expect(const MobileSettings().northliveEnabled, isFalse);
  });

  test('a wrong access code is refused', () {
    for (final code in ['', '0000', '1234', '14080', 'abcd']) {
      expect(MobileSettingsNotifier.isNorthliveCode(code), isFalse);
    }
  });
}
