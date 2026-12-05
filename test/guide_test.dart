import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/epg_programme.dart';
import 'package:xtremobile/features/iptv/screens/mobile_guide_screen.dart';

String b64(String s) => base64.encode(utf8.encode(s));

void main() {
  final at = DateTime(2026, 12, 5, 20, 55);
  int ts(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  test('listings: Base64 titles, timestamps, archive mark, sorted', () {
    final list = parseEpgListings([
      {
        'title': b64('Journal'),
        'start': '2026-12-05 20:00:00',
        'end': '2026-12-05 20:40:00',
        'start_timestamp': '${ts(DateTime(2026, 12, 5, 20))}',
        'stop_timestamp': '${ts(DateTime(2026, 12, 5, 20, 40))}',
        'has_archive': 1,
      },
      {
        'title': 'Film du soir',
        'description': b64('Un policier.'),
        'start': '2026-12-05 20:55:00',
        'end': '2026-12-05 22:40:00',
      },
      {'title': 'Sans heure'},
    ]);
    expect(list.map((p) => p.title), ['Journal', 'Film du soir']);
    expect(list.first.hasArchive, isTrue);
    expect(list.first.archiveStart, '2026-12-05:20-00');
    expect(list.last.description, 'Un policier.');
    expect(list.last.start, at);
    expect(list.last.isOnAt(DateTime(2026, 12, 5, 21)), isTrue);
  });

  test('overlapping entries are dropped', () {
    final list = parseEpgListings([
      {
        'title': 'A',
        'start': '2026-12-05 20:00:00',
        'end': '2026-12-05 21:00:00'
      },
      {
        'title': 'B',
        'start': '2026-12-05 20:30:00',
        'end': '2026-12-05 21:30:00'
      },
      {
        'title': 'C',
        'start': '2026-12-05 21:00:00',
        'end': '2026-12-05 22:00:00'
      },
    ]);
    expect(list.map((p) => p.title), ['A', 'C']);
  });

  test('windows of the guide', () {
    const span = Duration(hours: 3);
    final now = guideRange(GuideWindow.now, at, span);
    expect(now.start, DateTime(2026, 12, 5, 20, 30));
    expect(now.end, DateTime(2026, 12, 5, 23, 30));
    final earlier = guideRange(GuideWindow.earlier, at, span);
    expect(earlier.end, DateTime(2026, 12, 5, 21));
    expect(earlier.start, DateTime(2026, 12, 5, 18));
    final tonight =
        guideRange(GuideWindow.tonight, DateTime(2026, 12, 5, 9, 10), span);
    expect(tonight.start, DateTime(2026, 12, 5, 20, 30));
  });

  test('programmes between two times', () {
    final list = parseEpgListings([
      {
        'title': 'A',
        'start': '2026-12-05 18:00:00',
        'end': '2026-12-05 20:30:00'
      },
      {
        'title': 'B',
        'start': '2026-12-05 20:30:00',
        'end': '2026-12-05 21:00:00'
      },
      {
        'title': 'C',
        'start': '2026-12-05 23:30:00',
        'end': '2026-12-06 00:30:00'
      },
    ]);
    final shown = programmesBetween(
        list, DateTime(2026, 12, 5, 20, 30), DateTime(2026, 12, 5, 23, 30));
    expect(shown.map((p) => p.title), ['B']);
  });
}
