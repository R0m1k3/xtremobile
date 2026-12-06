import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/iptv_models.dart';
import 'package:xtremobile/features/iptv/services/xtream_service_mobile.dart';

Channel _channel(String id, String name, {String icon = ''}) => Channel(
      streamId: id,
      num: id,
      name: name,
      streamType: 'live',
      streamIcon: icon,
      categoryId: '1',
      categoryName: 'Sport',
    );

void main() {
  final before = [
    _channel('1', 'beIN Sports 1'),
    _channel('2', 'PPV 1 : PSG - OM 21:00'),
  ];

  test('same list is not a change', () {
    expect(
      XtreamServiceMobile.sameChannels(before, [
        _channel('1', 'beIN Sports 1'),
        _channel('2', 'PPV 1 : PSG - OM 21:00'),
      ]),
      isTrue,
    );
  });

  test('an event channel renamed is a change', () {
    expect(
      XtreamServiceMobile.sameChannels(before, [
        _channel('1', 'beIN Sports 1'),
        _channel('2', 'PPV 1 : Lyon - Lens 18:00'),
      ]),
      isFalse,
    );
  });

  test('a channel added, removed, moved or with a new logo is a change', () {
    expect(XtreamServiceMobile.sameChannels(before, before.sublist(0, 1)),
        isFalse);
    expect(
      XtreamServiceMobile.sameChannels(before, before.reversed.toList()),
      isFalse,
    );
    expect(
      XtreamServiceMobile.sameChannels(before, [
        before[0],
        _channel('2', 'PPV 1 : PSG - OM 21:00', icon: 'x.png'),
      ]),
      isFalse,
    );
  });
}
