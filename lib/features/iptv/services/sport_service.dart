import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:xtremobile/features/iptv/services/northlive_service.dart';

/// Sport channels (beIN SPORTS, Eurosport, RMC…) of gtazero.click, from
/// Michael's `refresh_bzzh_streams.py`.
///
/// The player page `hlsspanich.php?stream=H1` lists the stream's addresses
/// (`const streamUrls=[…]`, candyshop.st), each with a token `st=` and an
/// end `e=` (about 3 h). The app reads that page when a channel opens, and
/// the player reads it again every 27 minutes.

/// Stream ids of Sport channels: `sport:H1`.
const sportPrefix = 'sport:';

bool isSportId(String streamId) => streamId.startsWith(sportPrefix);

const _player = 'https://gtazero.click/hlsspanich.php?stream=';
const _refererPlayer = 'https://zonalive.click/';
const _refererCdn = 'https://gtazero.click/';
const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Headers the stream's server asks for.
const sportHeaders = {'User-Agent': _userAgent, 'Referer': _refererCdn};

/// Codes and names, read on the picture (28/11/2026). Codes that showed no
/// stream (H18, H21-H23) are listed anyway: the background check shows them
/// only if they come back.
const _names = {
  'H1': 'beIN SPORTS 1',
  'H2': 'beIN SPORTS 2',
  'H3': 'beIN SPORTS 3',
  'H4': 'beIN SPORTS 4 (MIX)',
  'H5': 'beIN SPORTS 5 (MIX)',
  'H6': 'beIN SPORTS 6 (MIX)',
  'H7': 'beIN SPORTS 7 (MIX)',
  'H8': 'beIN SPORTS 8 (MIX)',
  'H9': 'beIN SPORTS 9 (MIX)',
  'H10': 'beIN SPORTS 10 (MIX)',
  'H11': 'Sport H11',
  'H12': '+FOOT',
  'H13': '+SPORT (beIN SPORTS 1)',
  'H14': '+SPORT 360 DIRECT',
  'H15': 'EUROSPORT 1',
  'H16': 'EUROSPORT 2',
  'H17': 'RMC SPORT 1',
  'H18': 'Sport H18',
  'H19': "L'ÉQUIPE",
  'H20': 'LIGUE 1',
  'H21': 'Sport H21',
  'H22': 'Sport H22',
  'H23': 'Sport H23',
  'H24': 'TFOU',
  'H25': 'Sport H25',
  'H26': 'M6',
  'H27': 'W9',
  'H28': 'france.tv',
  'H29': 'france.tv 2',
  'H30': 'Okoo',
};

/// Every Sport channel, in code order.
final List<NorthliveChannel> sportChannels = [
  for (final e in _names.entries)
    NorthliveChannel(
      id: '$sportPrefix${e.key}',
      name: e.value,
      country: 'Sport',
      categories: const [],
      logo: '',
    ),
];

class SportClient {
  SportClient._();
  static final instance = SportClient._();

  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
      headers: {'User-Agent': _userAgent, 'Accept': '*/*'},
    ),
  );

  /// The stream's addresses, from its player page.
  Future<List<String>> _urls(String code) async {
    try {
      final r = await _dio.get<String>(
        '$_player${Uri.encodeQueryComponent(code)}',
        options: Options(headers: {'Referer': _refererPlayer}),
      );
      if (r.statusCode != 200) return const [];
      final m = RegExp(
        r'const streamUrls=(\[[^;]*?\]);',
        dotAll: true,
      ).firstMatch(r.data ?? '');
      if (m == null) return const [];
      final list = jsonDecode(m.group(1)!) as List;
      return [
        for (final u in list)
          if (u is String && u.startsWith('http')) u,
      ];
    } catch (e) {
      debugPrint('Sport: $code: $e');
      return const [];
    }
  }

  /// A live address for [streamId] (`sport:H1`), starting at address [skip]
  /// (the page gives two: edge.candyshop.st and candyshop.st). [stable]:
  /// see [NorthliveClient.probe].
  Future<NorthlivePlay?> resolve(
    String streamId, {
    int skip = 0,
    bool urgent = false,
    bool stable = false,
  }) async {
    final code = streamId.substring(sportPrefix.length);
    final urls = await _urls(code);
    for (var i = 0; i < urls.length; i++) {
      final url = urls[(skip + i) % urls.length];
      final live = await NorthliveClient.instance.probe(
        url,
        urgent: urgent,
        stable: stable,
        headers: sportHeaders,
      );
      if (!live) continue;
      final end = int.tryParse(Uri.parse(url).queryParameters['e'] ?? '');
      return NorthlivePlay(
        url: url,
        server: Uri.parse(url).host,
        expiresAt: end == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(end * 1000),
        headers: sportHeaders,
      );
    }
    return null;
  }
}
