/// What the provider knows of a film (`get_vod_info`): the page shown
/// before playing it.
class VodInfo {
  const VodInfo({
    this.plot = '',
    this.cast = '',
    this.director = '',
    this.genre = '',
    this.year = '',
    this.durationSeconds = 0,
    this.rating = '',
    this.trailerId = '',
    this.backdrop = '',
    this.cover = '',
    this.containerExtension = '',
  });

  factory VodInfo.fromJson(Map<dynamic, dynamic> json) {
    final info = json['info'] is Map ? json['info'] as Map : const {};
    final data =
        json['movie_data'] is Map ? json['movie_data'] as Map : const {};
    String text(Map<dynamic, dynamic> map, String key) {
      final value = map[key];
      if (value == null || value is List || value is Map) return '';
      return value.toString().trim();
    }

    String first(List<String> keys) {
      for (final key in keys) {
        final value = text(info, key);
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    final backdrops = info['backdrop_path'];
    final date = first(['releasedate', 'release_date', 'releaseDate']);
    return VodInfo(
      plot: first(['plot', 'description']),
      cast: first(['cast', 'actors']),
      director: first(['director']),
      genre: first(['genre']),
      year: RegExp(r'(19|20)\d{2}').stringMatch(date) ?? first(['year']),
      durationSeconds: _seconds(info),
      rating: first(['rating']),
      trailerId: youtubeId(first(['youtube_trailer', 'trailer'])),
      backdrop: backdrops is List && backdrops.isNotEmpty
          ? backdrops.first?.toString() ?? ''
          : (backdrops is String ? backdrops : ''),
      cover: first(['movie_image', 'cover_big', 'cover']),
      containerExtension: text(data, 'container_extension'),
    );
  }

  final String plot;
  final String cast;
  final String director;
  final String genre;
  final String year;
  final int durationSeconds;
  final String rating;

  /// YouTube video id, empty when the provider gives none.
  final String trailerId;
  final String backdrop;
  final String cover;
  final String containerExtension;

  /// « 1 h 52 », « 47 min », empty when unknown.
  String get durationLabel => formatDuration(durationSeconds);

  static int _seconds(Map<dynamic, dynamic> info) {
    final seconds = int.tryParse(info['duration_secs']?.toString() ?? '') ?? 0;
    if (seconds > 0) return seconds;
    // `01:52:10` or `112 min`.
    final text = info['duration']?.toString() ?? '';
    final clock = RegExp(r'^(\d+):(\d{2})(?::(\d{2}))?$').firstMatch(text);
    if (clock != null) {
      final a = int.parse(clock.group(1)!);
      final b = int.parse(clock.group(2)!);
      final c = clock.group(3);
      return c == null ? a * 60 + b : a * 3600 + b * 60 + int.parse(c);
    }
    final minutes = int.tryParse(RegExp(r'^\d+').stringMatch(text) ?? '');
    return minutes == null ? 0 : minutes * 60;
  }

  /// The id from a bare id or any usual YouTube address.
  static String youtubeId(String value) {
    final text = value.trim();
    if (text.isEmpty) return '';
    final inUrl =
        RegExp(r'(?:v=|youtu\.be/|embed/)([A-Za-z0-9_-]{11})').firstMatch(text);
    if (inUrl != null) return inUrl.group(1)!;
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(text) ? text : '';
  }
}

/// « 1 h 52 », « 47 min », « 34:12 » with [clock] (a position).
String formatDuration(int seconds, {bool clock = false}) {
  if (seconds <= 0) return '';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (clock) {
    final s = (seconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}
