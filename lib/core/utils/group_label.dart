/// A provider group name split into its country prefix, its own name and its
/// quality tags: `FR| CANAL+ LIVE ᴿᴬᵂ` → country `France`, name
/// `CANAL+ LIVE`, tags `RAW`. The prefix is written out once, quietly, under
/// the name instead of repeated as a code on every card.
class GroupLabel {
  const GroupLabel({required this.name, this.country, this.tags = const []});

  final String name;

  /// Country (or language) in plain words, `null` when the group has none.
  final String? country;

  /// Quality marks the provider wrote in superscript (`RAW`, `VIP RAW`,
  /// `4K 3840P`), turned into plain capitals so every font shows them.
  final List<String> tags;

  /// The country we live in: its groups come first everywhere.
  static const String home = 'France';

  static const Map<String, String> _countries = {
    'FR': 'France',
    'FRA': 'France',
    'BE': 'Belgique',
    'CH': 'Suisse',
    'LU': 'Luxembourg',
    'CA': 'Canada',
    'QC': 'Québec',
    'UK': 'Royaume-Uni',
    'GB': 'Royaume-Uni',
    'IE': 'Irlande',
    'US': 'États-Unis',
    'USA': 'États-Unis',
    'EN': 'Anglais',
    'ES': 'Espagne',
    'DE': 'Allemagne',
    'AT': 'Autriche',
    'IT': 'Italie',
    'PT': 'Portugal',
    'NL': 'Pays-Bas',
    'PL': 'Pologne',
    'RO': 'Roumanie',
    'TR': 'Turquie',
    'MA': 'Maroc',
    'DZ': 'Algérie',
    'TN': 'Tunisie',
    'AR': 'Arabe',
    'AF': 'Afrique',
    'AFR': 'Afrique',
    'BR': 'Brésil',
    'IN': 'Inde',
    'PK': 'Pakistan',
    'BN': 'Bengali',
    'AL': 'Albanie',
    'GR': 'Grèce',
    'CY': 'Chypre',
    'MT': 'Malte',
    'SE': 'Suède',
    'NO': 'Norvège',
    'DK': 'Danemark',
    'FI': 'Finlande',
    'IS': 'Islande',
    'RU': 'Russie',
    'UA': 'Ukraine',
    'LV': 'Lettonie',
    'LT': 'Lituanie',
    'HU': 'Hongrie',
    'CZ': 'Tchéquie',
    'BG': 'Bulgarie',
    'HR': 'Croatie',
    'SI': 'Slovénie',
    'SR': 'Serbie',
    'RS': 'Serbie',
    'BH': 'Bosnie',
    'BA': 'Bosnie',
    'MK': 'Macédoine du Nord',
    'CG': 'Monténégro',
    'ME': 'Monténégro',
    'EX': 'Ex-Yougoslavie',
    'EXYU': 'Ex-Yougoslavie',
    'IL': 'Israël',
    'IR': 'Iran',
    'KU': 'Kurde',
    'AG': 'Afghanistan',
    'GE': 'Géorgie',
    'AM': 'Arménie',
    'AZ': 'Azerbaïdjan',
    'KZ': 'Kazakhstan',
    'UZ': 'Ouzbékistan',
    'AU': 'Australie',
    'NZ': 'Nouvelle-Zélande',
    'MX': 'Mexique',
    'LA': 'Amérique latine',
    'LAT': 'Amérique latine',
    'BO': 'Bolivie',
    'CR': 'Costa Rica',
    'VE': 'Venezuela',
    'SU': 'Suriname',
    'SO': 'Somalie',
    'ASIA': 'Asie',
    'CN': 'Chine',
    'HK': 'Hong Kong',
    'JP': 'Japon',
    'KR': 'Corée',
    'TH': 'Thaïlande',
    'VI': 'Vietnam',
    'VN': 'Vietnam',
    'ID': 'Indonésie',
    'PH': 'Philippines',
    'INT': 'International',
    'PT/BR': 'Portugais',
  };

  /// Prefixes that are themes, not countries (`TS| TENNIS`, `RX| RELAX`).
  static const Set<String> _themes = {'TS', 'WT', 'RX', 'MC'};

  /// Group names that start with the country in full: `FRANCE SÉRIES`,
  /// `ITALY ANIME`, `QUÉBEC DOCUMENTAIRE`.
  static const Map<String, String> _countryWords = {
    'FRANCE': 'France',
    'FRENCH': 'France',
    'QUÉBEC': 'Québec',
    'QUEBEC': 'Québec',
    'BELGIUM': 'Belgique',
    'BELGIQUE': 'Belgique',
    'SUISSE': 'Suisse',
    'ITALY': 'Italie',
    'ITALIA': 'Italie',
    'GERMANY': 'Allemagne',
    'DEUTSCHLAND': 'Allemagne',
    'SPAIN': 'Espagne',
    'ESPAÑA': 'Espagne',
    'PORTUGAL': 'Portugal',
    'NETHERLANDS': 'Pays-Bas',
    'GREECE': 'Grèce',
    'GREEK': 'Grèce',
    'TURKISH': 'Turquie',
    'TURKSIH': 'Turquie',
    'TURKEY': 'Turquie',
    'ENGLISH': 'Anglais',
    'ALBANIA': 'Albanie',
    'INDIA': 'Inde',
    'INDIAN': 'Inde',
    'HINDI': 'Inde',
    'PAKISTAN': 'Pakistan',
    'SOMALIA': 'Somalie',
    'MALTA': 'Malte',
    'AFRICA': 'Afrique',
    'NORDIC': 'Pays nordiques',
    'SVENSKA': 'Suède',
    'DANSKE': 'Danemark',
    'NORGE': 'Norvège',
    'SUOMEN': 'Finlande',
    'POLAND': 'Pologne',
    'POLSKA': 'Pologne',
    'ROMANIA': 'Roumanie',
    'ARABIC': 'Arabe',
  };

  // `FR | Sport`, `FR| SPORT`, `|FR| Sport`, `FR - Sport`, `FR: Sport`,
  // `[FR] Sport`, `(FR) Sport`, `PT/BR - Filmes`, `4K| Relax`.
  static final RegExp _prefix = RegExp(
    r'^\s*(?:\|\s*([A-Za-z]{2,4})\s*\||\[\s*([A-Za-z]{2,4})\s*\]|\(\s*([A-Za-z]{2,4})\s*\)|([A-Za-z0-9]{2,4}(?:/[A-Za-z]{2,4})?)\s*(?:\||:|-|–|»))\s*(.+)$',
  );

  static final RegExp _quality = RegExp(r'^\d{1,2}K$');

  factory GroupLabel.parse(String raw) {
    final split = _splitTags(raw);
    final text = split.text;
    final tags = split.tags;

    final match = _prefix.firstMatch(text);
    if (match != null) {
      final code =
          (match[1] ?? match[2] ?? match[3] ?? match[4] ?? '').toUpperCase();
      final rest = match[5]!.trim();
      if (rest.isNotEmpty) {
        // `4K| RELAX`: a quality, not a country.
        if (_quality.hasMatch(code)) {
          return GroupLabel(name: rest, tags: {code, ...tags}.toList());
        }
        if (_themes.contains(code)) {
          return GroupLabel(name: rest, tags: tags);
        }
        // Only a real code counts: `Sport - Live` must not become `Sport`.
        final letters = !code.contains(RegExp(r'\d'));
        final isCode = _countries.containsKey(code) ||
            (letters && match[4] == null && code.isNotEmpty) ||
            (letters &&
                match[4] != null &&
                match[4] == match[4]!.toUpperCase());
        if (isCode) {
          return GroupLabel(
            name: rest,
            country: _countries[code] ?? code,
            tags: tags,
          );
        }
      }
    }

    // `FRANCE SÉRIES`: the country in full, then the name.
    final space = text.indexOf(' ');
    if (space > 0) {
      final word = text.substring(0, space).toUpperCase();
      final rest = text.substring(space + 1).trim();
      final country = _countryWords[word];
      if (country != null && rest.isNotEmpty) {
        return GroupLabel(name: rest, country: country, tags: tags);
      }
    }

    // `4K| ᵁᴴᴰ ³⁸⁴⁰ᴾ`: nothing but tags, they become the name.
    if (text.isEmpty || RegExp(r'^[A-Za-z0-9]{2,4}\s*\|?$').hasMatch(text)) {
      final all = [
        if (text.isNotEmpty) text.replaceAll('|', '').trim(),
        ...tags,
      ];
      return GroupLabel(name: all.join(' '));
    }
    return GroupLabel(name: text, tags: tags);
  }

  /// Whether the group belongs to [home] (France): by its prefix, or by the
  /// word itself in the name (`VIP FRANCE`).
  bool get isHome {
    if (country != null) return country == home;
    return name.toUpperCase().contains(home.toUpperCase());
  }

  /// A group of another country in French: `CA| GENERAL FR`,
  /// `BELGIUM SERIES (FR)` (not `VOSTFR`).
  bool get isFrenchSpeaking =>
      !isHome && _frenchMark.hasMatch(name.toUpperCase());

  static final RegExp _frenchMark = RegExp(r'(^|[^A-Z])FR([^A-Z]|$)');

  /// Adult content (`FOR ADULTS`, `XXX`, `18+`), but not the cartoons of
  /// `ADULT SWIM`.
  bool get isAdult => _adult.hasMatch('${country ?? ''} $name'.toUpperCase());

  static final RegExp _adult = RegExp(
    r'\bADULTS?\b(?![\s-]*SWIM)|\bXXX\b|\b18\s*\+|\+\s*18\b',
  );

  /// Whether the group is French or in French: its titles come first in a
  /// search.
  bool get isFrench => isHome || isFrenchSpeaking;

  /// Groups of [home] first, then the others sorted by their tag (the
  /// country shown under the name, or the prefix code such as `8K`, `TS`),
  /// A to Z without regard to accents; groups without a tag come last,
  /// A to Z by name. Inside one tag, the provider's order is kept (it puts
  /// its main groups first).
  static List<T> homeFirst<T>(
    Iterable<T> items,
    String Function(T item) nameOf,
  ) {
    final home = <T>[];
    final tagged = <(String, int, T)>[];
    final untagged = <(String, int, T)>[];
    var index = 0;
    for (final item in items) {
      final raw = nameOf(item);
      final label = GroupLabel.parse(raw);
      if (label.isHome) {
        home.add(item);
        continue;
      }
      final tag = label.country ?? _prefixCode(raw);
      if (tag != null) {
        tagged.add((sortKey(tag), index++, item));
      } else {
        untagged.add((sortKey(label.name), index++, item));
      }
    }
    int byKey((String, int, T) a, (String, int, T) b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    }

    tagged.sort(byKey);
    untagged.sort(byKey);
    return [
      ...home,
      for (final e in tagged) e.$3,
      for (final e in untagged) e.$3,
    ];
  }

  /// The code before the separator (`8K| SPORT` → `8K`), `null` when the
  /// name has none.
  static String? _prefixCode(String raw) {
    final match = _prefix.firstMatch(_splitTags(raw).text);
    if (match == null) return null;
    final code = match[1] ?? match[2] ?? match[3] ?? match[4];
    return code?.toUpperCase();
  }

  /// Upper case without accents: `États-Unis` sorts with the E.
  static String sortKey(String text) {
    final out = StringBuffer();
    for (final char in text.toUpperCase().split('')) {
      out.write(_unaccent[char] ?? char);
    }
    return out.toString().trim();
  }

  /// Whether the group [raw] answers [query], on its name and its tags: the
  /// country (`France` finds `FR| SPORT`), the prefix code (`8K`), the
  /// superscript mentions (`VIP` finds `ⱽᴵᴾ`). Every word of the query must
  /// be found, without case or accents.
  static bool matches(String raw, String query) {
    final words = sortKey(query).split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return true;
    final label = GroupLabel.parse(raw);
    final haystack = sortKey([
      plain(raw),
      label.name,
      if (label.country != null) label.country!,
      ...label.tags,
      _prefixCode(raw) ?? '',
    ].join(' '));
    return words.every(haystack.contains);
  }

  static const Map<String, String> _unaccent = {
    'À': 'A', 'Â': 'A', 'Ä': 'A', 'Á': 'A', 'Ã': 'A', 'Å': 'A', //
    'Ç': 'C', 'É': 'E', 'È': 'E', 'Ê': 'E', 'Ë': 'E',
    'Î': 'I', 'Ï': 'I', 'Í': 'I', 'Ì': 'I', 'Ñ': 'N',
    'Ô': 'O', 'Ö': 'O', 'Ó': 'O', 'Ò': 'O', 'Õ': 'O',
    'Û': 'U', 'Ü': 'U', 'Ú': 'U', 'Ù': 'U', 'Ÿ': 'Y',
  };

  /// Country and tags on one quiet line (`France · VIP RAW`), `null` when
  /// there is neither. The country is left out when it repeats the name
  /// (`BE | Belgique`).
  String? get subtitle {
    final parts = [
      if (country != null && country!.toLowerCase() != name.toLowerCase())
        country!,
      ...tags,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// `France · RAW · 48 chaînes`, `France`, `48 chaînes` or empty.
  String meta({int? channelCount}) {
    final parts = [
      if (country != null) country!,
      ...tags,
      if (channelCount != null)
        channelCount == 1 ? '1 chaîne' : '$channelCount chaînes',
    ];
    return parts.join(' · ');
  }

  // ─── Superscripts ─────────────────────────────────────────────────────────

  static const Map<String, String> _superscripts = {
    'ᴬ': 'A', 'ᴮ': 'B', 'ᶜ': 'C', 'ᴰ': 'D', 'ᴱ': 'E', 'ᶠ': 'F', 'ᴳ': 'G', //
    'ᴴ': 'H', 'ᴵ': 'I', 'ᴶ': 'J', 'ᴷ': 'K', 'ᴸ': 'L', 'ᴹ': 'M', 'ᴺ': 'N',
    'ᴼ': 'O', 'ᴾ': 'P', 'ꟴ': 'Q', 'ᴿ': 'R', 'ˢ': 'S', 'ᵀ': 'T', 'ᵁ': 'U',
    'ⱽ': 'V', 'ᵂ': 'W', 'ˣ': 'X', 'ʸ': 'Y', 'ᶻ': 'Z',
    'ᵃ': 'A', 'ᵇ': 'B', 'ᵈ': 'D', 'ᵉ': 'E', 'ᵍ': 'G', 'ʰ': 'H', 'ⁱ': 'I',
    'ᶦ': 'I', 'ʲ': 'J', 'ᵏ': 'K', 'ˡ': 'L', 'ᵐ': 'M', 'ⁿ': 'N', 'ᵒ': 'O',
    'ᵖ': 'P', 'ʳ': 'R', 'ᵗ': 'T', 'ᵘ': 'U', 'ᵛ': 'V', 'ʷ': 'W', 'ᶰ': 'N',
    '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6',
    '⁷': '7', '⁸': '8', '⁹': '9', '⁺': '+',
    // Small capitals (`ʜᴅ`), used the same way.
    'ᴀ': 'A', 'ʙ': 'B', 'ᴄ': 'C', 'ᴅ': 'D', 'ᴇ': 'E', 'ꜰ': 'F', 'ɢ': 'G',
    'ʜ': 'H', 'ɪ': 'I', 'ᴊ': 'J', 'ᴋ': 'K', 'ʟ': 'L', 'ᴍ': 'M', 'ɴ': 'N',
    'ᴏ': 'O', 'ᴘ': 'P', 'ʀ': 'R', 'ꜱ': 'S', 'ᴛ': 'T', 'ᴜ': 'U', 'ᴠ': 'V',
    'ᴡ': 'W', 'ʏ': 'Y', 'ᴢ': 'Z',
  };

  static bool _isSuper(String char) => _superscripts.containsKey(char);

  /// `VIP: TF1 ᴿᴬᵂ` → `VIP: TF1 RAW`: superscript letters as plain capitals,
  /// for channel names shown in fonts that lack those glyphs.
  static String plain(String raw) {
    if (!raw.runes.any((r) => r > 0x7F)) return raw;
    final out = StringBuffer();
    for (final char in raw.split('')) {
      out.write(_superscripts[char] ?? char);
    }
    return out.toString();
  }

  /// Takes the superscript runs out of [raw]: `FRANCE ⱽᴵᴾ ᴿᴬᵂ` → text
  /// `FRANCE`, tags `[VIP RAW]`. Neighbouring runs (only spaces or `/`
  /// between them) make one tag.
  static ({String text, List<String> tags}) _splitTags(String raw) {
    final chars = raw.split('');
    if (!chars.any(_isSuper)) return (text: raw.trim(), tags: const []);

    final text = StringBuffer();
    final tags = <String>[];
    var i = 0;
    while (i < chars.length) {
      if (!_isSuper(chars[i])) {
        text.write(chars[i]);
        i++;
        continue;
      }
      final tag = StringBuffer();
      var end = i;
      while (end < chars.length) {
        final c = chars[end];
        if (_isSuper(c)) {
          tag.write(_superscripts[c]);
          end++;
          continue;
        }
        // A space or slash only joins two superscript runs.
        if ((c == ' ' || c == '/') &&
            end + 1 < chars.length &&
            (_isSuper(chars[end + 1]) ||
                (chars[end + 1] == ' ' &&
                    end + 2 < chars.length &&
                    _isSuper(chars[end + 2])))) {
          if (!tag.toString().endsWith(c)) tag.write(c);
          end++;
          continue;
        }
        break;
      }
      tags.add(tag.toString().replaceAll(RegExp(r'\s+'), ' ').trim());
      i = end;
    }
    final cleaned = text
        .toString()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'\s*/\s*$'), '')
        .trim();
    return (text: cleaned, tags: tags);
  }
}
