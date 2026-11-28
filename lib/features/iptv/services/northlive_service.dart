import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';

/// NorthLive channels, served by `server/northlive` (see its README).
///
/// The server keeps re-checking every channel and lists only the servers that
/// answered. The stream address itself is asked for at play time
/// ([NorthliveCatalogNotifier.play]): its token is new, and the player asks
/// again every 27 minutes, before the token (about an hour) runs out.

/// Stream ids of NorthLive channels start with this prefix (`northlive:slug`):
/// they have no Xtream EPG.
const northlivePrefix = 'northlive:';

bool isNorthliveId(String streamId) => streamId.startsWith(northlivePrefix);

/// One working server of a channel (`Serveur 1`, `Serveur B`…).
class NorthliveServer {
  const NorthliveServer({required this.label, required this.slug});

  final String label;
  final String slug;

  factory NorthliveServer.fromJson(Map<String, dynamic> json) =>
      NorthliveServer(
        label: json['label']?.toString() ?? 'Serveur',
        slug: json['slug']?.toString() ?? '',
      );
}

/// An address to play, with its token's end.
class NorthlivePlay {
  const NorthlivePlay({required this.url, required this.label, this.expiresAt});

  final String url;
  final String label;
  final DateTime? expiresAt;
}

class NorthliveChannel {
  const NorthliveChannel({
    required this.id,
    required this.name,
    required this.country,
    required this.categories,
    required this.logo,
    required this.servers,
  });

  final String id;
  final String name;
  final String country;
  final List<String> categories;
  final String logo;

  /// Working servers, the provider's main one first.
  final List<NorthliveServer> servers;

  /// Group shown in the app: the country, or « International ».
  String get group => country.isEmpty ? 'International' : country;

  factory NorthliveChannel.fromJson(Map<String, dynamic> json) {
    return NorthliveChannel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      country: json['country']?.toString() ?? '',
      categories: [
        for (final c in (json['categories'] as List?) ?? const []) c.toString(),
      ],
      logo: json['logo']?.toString() ?? '',
      servers: [
        for (final s in (json['servers'] as List?) ?? const [])
          if (s is Map<String, dynamic>) NorthliveServer.fromJson(s),
      ],
    );
  }

  /// The same channel in the app's Live TV model, so the usual rows and
  /// player show it.
  model.Channel toChannel() => model.Channel(
        streamId: id.startsWith(northlivePrefix) ? id : '$northlivePrefix$id',
        num: '',
        name: name,
        streamType: 'live',
        streamIcon: logo,
        categoryId: group,
        categoryName: categories.isEmpty ? group : categories.join(' · '),
      );
}

class NorthliveCatalog {
  NorthliveCatalog({
    required this.channels,
    required this.generatedAt,
    required this.fetchedAt,
  });

  final List<NorthliveChannel> channels;
  final DateTime generatedAt;
  final DateTime fetchedAt;

  late final Map<String, NorthliveChannel> _byStreamId = {
    for (final c in channels) c.toChannel().streamId: c,
  };

  NorthliveChannel? byStreamId(String streamId) => _byStreamId[streamId];

  /// Groups (countries) by number of channels, largest first; France leads.
  late final List<MapEntry<String, List<NorthliveChannel>>> groups = () {
    final map = <String, List<NorthliveChannel>>{};
    for (final c in channels) {
      (map[c.group] ??= []).add(c);
    }
    final entries = map.entries.toList()
      ..sort((a, b) {
        if (a.key == 'France') return -1;
        if (b.key == 'France') return 1;
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
    return entries;
  }();

  factory NorthliveCatalog.fromJson(Map<String, dynamic> json) {
    final gen = json['generated_at'];
    return NorthliveCatalog(
      channels: [
        for (final c in (json['channels'] as List?) ?? const [])
          if (c is Map<String, dynamic>) NorthliveChannel.fromJson(c),
      ].where((c) => c.servers.isNotEmpty).toList(),
      generatedAt: gen is num
          ? DateTime.fromMillisecondsSinceEpoch(gen.toInt() * 1000)
          : DateTime.now(),
      fetchedAt: DateTime.now(),
    );
  }
}

/// Raised when no NorthLive server address is set in the settings.
class NorthliveNotConfigured implements Exception {
  const NorthliveNotConfigured();
  @override
  String toString() => 'Adresse du serveur NorthLive non réglée';
}

/// The NorthLive catalogue, reloaded every 27 minutes while something
/// watches it (the NorthLive screen or the player).
class NorthliveCatalogNotifier extends AsyncNotifier<NorthliveCatalog> {
  static const refreshEvery = Duration(minutes: 27);

  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 30),
      responseType: ResponseType.json,
    ),
  );
  Timer? _timer;

  @override
  Future<NorthliveCatalog> build() async {
    final url = ref.watch(mobileSettingsProvider.select((s) => s.northliveUrl));
    _timer?.cancel();
    ref.onDispose(() => _timer?.cancel());
    if (url.isEmpty) throw const NorthliveNotConfigured();
    final catalog = await _fetch(url);
    _timer = Timer.periodic(refreshEvery, (_) => refresh());
    return catalog;
  }

  Future<NorthliveCatalog> _fetch(String url) async {
    final response = await _dio.get<dynamic>(url);
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Réponse NorthLive illisible');
    }
    return NorthliveCatalog.fromJson(data);
  }

  /// Reload in place; the previous list stays on screen if it fails.
  Future<void> refresh() async {
    final url = ref.read(mobileSettingsProvider).northliveUrl;
    if (url.isEmpty) return;
    try {
      final catalog = await _fetch(url);
      state = AsyncData(catalog);
    } catch (e) {
      debugPrint('NorthLive: refresh failed: $e');
      if (!state.hasValue) state = AsyncError(e, StackTrace.current);
    }
  }

  /// A new address for [streamId] on server [serverIndex] (0 = main, then
  /// round the channel's working servers), from the server's `/play`.
  Future<NorthlivePlay?> play(String streamId, {int serverIndex = 0}) async {
    final base = ref.read(mobileSettingsProvider).northliveUrl;
    if (base.isEmpty) throw const NorthliveNotConfigured();
    final servers = state.valueOrNull?.byStreamId(streamId)?.servers ?? [];
    final server =
        servers.isEmpty ? null : servers[serverIndex % servers.length];

    final uri = Uri.parse(base);
    final path = uri.path.endsWith('channels.json')
        ? '${uri.path.substring(0, uri.path.length - 'channels.json'.length)}play'
        : '/play';
    final playUri = uri.replace(
      path: path,
      queryParameters: {
        ...uri.queryParameters,
        'id': streamId,
        if (server != null && server.slug.isNotEmpty) 'server': server.slug,
      },
    );
    try {
      final response = await _dio.getUri<dynamic>(playUri);
      final data = response.data;
      if (data is! Map<String, dynamic>) return null;
      final url = data['url']?.toString() ?? '';
      if (url.isEmpty) return null;
      final exp = data['expires_at'];
      return NorthlivePlay(
        url: url,
        label: data['label']?.toString() ?? server?.label ?? '',
        expiresAt: exp is num
            ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000)
            : null,
      );
    } on DioException catch (e) {
      debugPrint('NorthLive: play $streamId failed: $e');
      return null;
    }
  }
}

final northliveCatalogProvider =
    AsyncNotifierProvider<NorthliveCatalogNotifier, NorthliveCatalog>(
  NorthliveCatalogNotifier.new,
);
