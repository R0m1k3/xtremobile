import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/utils/group_label.dart';

void main() {
  group('GroupLabel.parse', () {
    test('splits the usual provider prefixes', () {
      for (final raw in [
        'FR | Sport',
        'FR| Sport',
        '|FR| Sport',
        'FR - Sport',
        'FR: Sport',
        '[FR] Sport',
        '(FR) Sport',
        'fr | Sport',
      ]) {
        final label = GroupLabel.parse(raw);
        expect(label.name, 'Sport', reason: raw);
        expect(label.country, 'France', reason: raw);
      }
    });

    test('keeps an unknown upper-case code as is', () {
      final label = GroupLabel.parse('EXYU | Sport');
      expect(label.country, 'Ex-Yougoslavie');
      final unknown = GroupLabel.parse('XYZ | Films');
      expect(unknown.name, 'Films');
      expect(unknown.country, 'XYZ');
    });

    test('leaves names without a prefix untouched', () {
      expect(GroupLabel.parse('Sport').name, 'Sport');
      expect(GroupLabel.parse('Sport').country, isNull);
      expect(GroupLabel.parse('4K UHD').name, '4K UHD');
      // A lower-case word before a dash is not a country code.
      final label = GroupLabel.parse('Info - Monde');
      expect(label.name, 'Info - Monde');
      expect(label.country, isNull);
    });

    test('keeps the rest of the name intact', () {
      final label = GroupLabel.parse('BE | Infos | Wallonie');
      expect(label.name, 'Infos | Wallonie');
      expect(label.country, 'Belgique');
    });
  });

  group('GroupLabel.meta', () {
    test('joins country and channel count', () {
      const label = GroupLabel(name: 'Sport', country: 'France');
      expect(label.meta(channelCount: 36), 'France · 36 chaînes');
      expect(label.meta(channelCount: 1), 'France · 1 chaîne');
      expect(label.meta(), 'France');
      expect(
          const GroupLabel(name: 'Sport').meta(channelCount: 2), '2 chaînes');
      expect(const GroupLabel(name: 'Sport').meta(), '');
    });
  });

  group('GroupLabel with the World 8K naming', () {
    test('superscript marks become plain tags', () {
      final raw = GroupLabel.parse('FR| CANAL+ LIVE ᴿᴬᵂ');
      expect(raw.name, 'CANAL+ LIVE');
      expect(raw.country, 'France');
      expect(raw.tags, ['RAW']);
      expect(raw.subtitle, 'France · RAW');
      expect(raw.meta(channelCount: 20), 'France · RAW · 20 chaînes');

      final vip = GroupLabel.parse('FR| FRANCE ⱽᴵᴾ ᴿᴬᵂ');
      expect(vip.name, 'FRANCE');
      expect(vip.tags, ['VIP RAW']);
      // The country is not repeated under a name that says it already.
      expect(vip.subtitle, 'VIP RAW');

      expect(GroupLabel.parse('UK| GENERAL ᴴᴰ/ᴿᴬᵂ').tags, ['HD/RAW']);
      expect(
        GroupLabel.parse('NETFLIX SERIES ⁴ᴷ ³⁸⁴⁰ᴾ ᴰᵒˡᵇʸ ⱽᶦˢᶦᵒⁿ').tags,
        ['4K 3840P DOLBY VISION'],
      );
    });

    test('films and series prefixes are understood', () {
      final film = GroupLabel.parse('FR - FILM ⁴ᴷ ᴴᴰᴿ ᴰᴼᴸᴮʸ ᴬᵁᴰᴵᴼ');
      expect(film.name, 'FILM');
      expect(film.country, 'France');
      final series = GroupLabel.parse('FRANCE SÉRIES');
      expect(series.name, 'SÉRIES');
      expect(series.country, 'France');
      expect(GroupLabel.parse('QUÉBEC SERIES').country, 'Québec');
      expect(GroupLabel.parse('PT/BR - FILMES 2025-2026').country, 'Portugais');
    });

    test('qualities and themes are not shown as countries', () {
      final sport = GroupLabel.parse('8K| SPORT ON AIR ⁸ᴷ');
      expect(sport.name, 'SPORT ON AIR');
      expect(sport.country, isNull);
      expect(sport.tags, ['8K']);
      expect(GroupLabel.parse('4K| ᵁᴴᴰ ³⁸⁴⁰ᴾ').name, '4K UHD 3840P');
      final tennis = GroupLabel.parse('TS| TENNIS LIVE');
      expect(tennis.name, 'TENNIS LIVE');
      expect(tennis.country, isNull);
      expect(GroupLabel.parse('IE| SPORTS').country, 'Irlande');
    });

    test('plain() spells superscripts and small capitals out', () {
      expect(GroupLabel.plain('VIP: TF1 ᴿᴬᵂ'), 'VIP: TF1 RAW');
      expect(GroupLabel.plain('EXXEN SPORTS ʜᴅ'), 'EXXEN SPORTS HD');
      expect(GroupLabel.plain("L'ÉQUIPE"), "L'ÉQUIPE");
    });
  });

  group('GroupLabel.homeFirst', () {
    test('France first, then the other tags A to Z, untagged groups last', () {
      final sorted = GroupLabel.homeFirst(
        [
          'UK| NEWS',
          'FOR ADULTS',
          'FR| SPORT HD/4K',
          'FRANCE SÉRIES',
          'US| SPORTS',
          'AFR| CANAL+ VIP',
          'CA| GENERAL FR',
          'FR - FILM',
          'DE| FILME',
          'UK| SPORTS',
          'BELGIUM SERIES (FR)',
          '8K| SPORT ON AIR',
          'VIP FRANCE',
          'ALLEMAGNE KIDS',
          'NETFLIX ADULT-SWIM',
        ],
        (g) => g,
      );
      expect(sorted, [
        // France, in the provider's order.
        'FR| SPORT HD/4K',
        'FRANCE SÉRIES',
        'FR - FILM',
        'VIP FRANCE',
        // Tags A to Z: 8K, Afrique, Allemagne, Belgique, Canada,
        // États-Unis, Royaume-Uni (provider's order inside one tag).
        '8K| SPORT ON AIR',
        'AFR| CANAL+ VIP',
        'DE| FILME',
        'BELGIUM SERIES (FR)',
        'CA| GENERAL FR',
        'US| SPORTS',
        'UK| NEWS',
        'UK| SPORTS',
        // No tag: A to Z by name.
        'ALLEMAGNE KIDS',
        'FOR ADULTS',
        'NETFLIX ADULT-SWIM',
      ]);
    });

    test('adult groups, not the ADULT SWIM cartoons', () {
      expect(GroupLabel.parse('FOR ADULTS').isAdult, isTrue);
      expect(GroupLabel.parse('XXX| HOT').isAdult, isTrue);
      expect(GroupLabel.parse('ADULTES 18+').isAdult, isTrue);
      expect(GroupLabel.parse('HBO MAX (ADULT SWIM)').isAdult, isFalse);
      expect(GroupLabel.parse('DISNEY+ ADULT SWIM').isAdult, isFalse);
    });
  });

  group('GroupLabel.matches', () {
    test('finds a group by its name, without case or accents', () {
      expect(GroupLabel.matches('FR| SÉRIES POLICIÈRES', 'policieres'), isTrue);
      expect(GroupLabel.matches('FR| SPORT', 'cinema'), isFalse);
    });

    test('finds a group by its country, written in full or as a code', () {
      expect(GroupLabel.matches('FR| SPORT', 'france'), isTrue);
      expect(GroupLabel.matches('FR| SPORT', 'fr'), isTrue);
      expect(GroupLabel.matches('DE| SPORT', 'allemagne'), isTrue);
      expect(GroupLabel.matches('FRANCE SÉRIES', 'france'), isTrue);
    });

    test('finds a group by its superscript tags and its prefix code', () {
      expect(GroupLabel.matches('FRANCE ⱽᴵᴾ ᴿᴬᵂ', 'vip'), isTrue);
      expect(GroupLabel.matches('FRANCE ⱽᴵᴾ ᴿᴬᵂ', 'raw'), isTrue);
      expect(GroupLabel.matches('8K| SPORT', '8k'), isTrue);
    });

    test('every word must be found, in the name or the tags', () {
      expect(GroupLabel.matches('FR| SPORT ᴿᴬᵂ', 'france sport'), isTrue);
      expect(GroupLabel.matches('FR| SPORT ᴿᴬᵂ', 'raw sport'), isTrue);
      expect(GroupLabel.matches('FR| SPORT', 'allemagne sport'), isFalse);
      expect(GroupLabel.matches('FR| SPORT', '  '), isTrue);
    });
  });
}
