import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/epg_programme.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/features/iptv/screens/mobile_replay_screen.dart';
import 'package:xtremobile/features/iptv/widgets/replay_picker.dart';

EpgProgramme prog(
  DateTime start,
  DateTime end, {
  bool archive = true,
  String? provider,
}) =>
    EpgProgramme(
      title: 'P',
      start: start,
      end: end,
      hasArchive: archive,
      providerStart: provider ??
          '${start.year}-${start.month.toString().padLeft(2, '0')}-'
              '${start.day.toString().padLeft(2, '0')} '
              '${start.hour.toString().padLeft(2, '0')}:'
              '${start.minute.toString().padLeft(2, '0')}:00',
    );

void main() {
  test('replay start: 2 min early, in the provider time zone, past midnight',
      () {
    final p = prog(
      DateTime(2026, 12, 14, 1),
      DateTime(2026, 12, 14, 2),
      provider: '2026-12-14 00:01:00',
    );
    expect(p.replayStart, '2026-12-13:23-59');
    // 60 min + 2 before + 10 after.
    expect(p.replayMinutes, 72);
  });

  test('unreadable provider time: no replay', () {
    final p = prog(
      DateTime(2026, 12, 14, 1),
      DateTime(2026, 12, 14, 2),
      provider: 'demain',
    );
    expect(p.replayStart, '');
    expect(p.canReplayAt(DateTime(2026, 12, 15)), isFalse);
  });

  test('days: only recorded and started programmes, latest first', () {
    final now = DateTime(2026, 12, 16, 12);
    final days = replayDays([
      prog(DateTime(2026, 12, 14, 20), DateTime(2026, 12, 14, 21)),
      prog(DateTime(2026, 12, 16, 9), DateTime(2026, 12, 16, 10)),
      prog(DateTime(2026, 12, 16, 11), DateTime(2026, 12, 16, 13)),
      prog(DateTime(2026, 12, 16, 13), DateTime(2026, 12, 16, 14)),
      prog(
        DateTime(2026, 12, 15, 8),
        DateTime(2026, 12, 15, 9),
        archive: false,
      ),
    ], now);
    expect(days.map((d) => replayDayLabel(d.day, now)), [
      'Aujourd’hui',
      'lun. 14',
    ]);
    expect(days.first.programmes.map((p) => p.start.hour), [11, 9]);
  });

  test('times line', () {
    expect(
      programmeTimes(
        prog(DateTime(2026, 12, 16, 20, 55), DateTime(2026, 12, 16, 22, 30)),
      ),
      '20:55 – 22:30 · 1 h 35',
    );
    expect(replayDayLabel(DateTime(2026, 12, 15), DateTime(2026, 12, 16, 9)),
        'Hier');
  });

  test('replay groups: only channels with catch-up, France first', () {
    model.Channel ch(String id, String cat, int days) => model.Channel(
          streamId: id,
          name: 'C$id',
          num: id,
          streamType: 'live',
          categoryId: cat,
          categoryName: '',
          archiveDays: days,
        );
    final groups = replayGroups(
      const [
        model.Category(categoryId: '1', categoryName: 'UK| SPORTS'),
        model.Category(categoryId: '2', categoryName: 'FR| GÉNÉRALISTES'),
        model.Category(categoryId: '3', categoryName: 'BE| BELGIQUE'),
      ],
      [
        ch('a', '1', 3),
        ch('b', '2', 0),
        ch('c', '3', 7),
        ch('d', '1', 3),
        ch('e', '9', 3),
      ],
    );
    expect(groups.map((g) => g.name).toList()..remove('Autres chaînes'), [
      'BE| BELGIQUE',
      'UK| SPORTS',
    ]);
    expect(groups.firstWhere((g) => g.name == 'UK| SPORTS').channels
        .map((c) => c.streamId), ['a', 'd']);
  });
}
