import 'dart:convert';

/// One programme of a channel's guide, from `get_simple_data_table`.
class EpgProgramme {
  const EpgProgramme({
    required this.title,
    required this.start,
    required this.end,
    this.description = '',
    this.hasArchive = false,
    this.providerStart = '',
  });

  final String title;
  final String description;
  final DateTime start;
  final DateTime end;

  /// The provider keeps a recording of it (catch-up).
  final bool hasArchive;

  /// `2026-12-05 20:55:00` as the provider wrote it, in its own time zone:
  /// the catch-up URL wants that time, not ours.
  final String providerStart;

  Duration get length => end.difference(start);

  bool isOnAt(DateTime moment) =>
      !moment.isBefore(start) && moment.isBefore(end);

  /// [providerStart] as the catch-up URL writes it: `2026-12-05:20-55`.
  String get archiveStart {
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}):(\d{2})')
        .firstMatch(providerStart);
    return m == null ? '' : '${m[1]}:${m[2]}-${m[3]}';
  }

  /// An entry of `epg_listings`; null when it has no usable times. Times come
  /// from the Unix timestamps when given (no time zone guess), else from the
  /// `start` / `end` text.
  static EpgProgramme? fromJson(Map<String, dynamic> json) {
    DateTime? time(String stamp, String text) {
      final seconds = int.tryParse(json[stamp]?.toString() ?? '');
      if (seconds != null && seconds > 0) {
        return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      }
      return DateTime.tryParse(json[text]?.toString() ?? '');
    }

    final start = time('start_timestamp', 'start');
    final end = time('stop_timestamp', 'end') ?? time('stop_timestamp', 'stop');
    if (start == null || end == null || !end.isAfter(start)) return null;
    return EpgProgramme(
      title: _decode(json['title']),
      description: _decode(json['description']),
      start: start,
      end: end,
      hasArchive: json['has_archive']?.toString() == '1',
      providerStart: json['start']?.toString() ?? '',
    );
  }

  /// Xtream sends titles in Base64; some panels send plain text.
  static String _decode(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return '';
    try {
      return utf8.decode(base64.decode(text)).trim();
    } catch (_) {
      return text;
    }
  }
}

/// The programmes of [listings] in time order, without overlaps.
List<EpgProgramme> parseEpgListings(Object? listings) {
  if (listings is! List) return const [];
  final out = <EpgProgramme>[
    for (final item in listings)
      if (item is Map)
        if (EpgProgramme.fromJson(Map<String, dynamic>.from(item))
            case final p?)
          p,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final clean = <EpgProgramme>[];
  for (final p in out) {
    if (clean.isNotEmpty && p.start.isBefore(clean.last.end)) continue;
    clean.add(p);
  }
  return clean;
}
