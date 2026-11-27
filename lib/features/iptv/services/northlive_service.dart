import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xtremobile/core/models/iptv_models.dart' as model;
import 'package:xtremobile/mobile/providers/mobile_settings_providers.dart';

/// NorthLive channels, served by `server/northlive` (see its README).
///
/// The server gathers fresh stream tokens every 27 minutes and drops dead
/// streams, so every channel here has at least one server that answered.
/// A token lasts about an hour: the player asks [NorthliveCatalogNotifier.urlFor]
/// for a fresh address before the current one expires.

/// Stream ids of NorthLive channels start with this prefix (`northlive:slug`):
/// they have no Xtream EPG.
const northlivePrefix = 'northlive:';

bool isNorthliveId(String streamId) => streamId.startsWith(northlivePrefix);

class NorthliveServer {
  const NorthliveServer({
    required this.label,
    required this.url,
    this.expiresAt,
  });

  final String label;
  final String url;

  /// When the token in [url] stops working; null when it has none.
  final DateTime? expiresAt;

  factory NorthliveServer.fromJson(Map<String, dynamic> json) {
    final exp = json['expires_at'];
    return NorthliveServer(
      label: json['label']?.toString() ?? 'Serveur',
      url: json['url']?.toString() ?? '',
      expiresAt: exp is num
          ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000)
          : null,
    );
  }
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
      ].where((s) => s.url.isNotEmpty).toList(),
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

  /// A token closer than this to its end is not handed to the player.
  static const _tokenMargin = Duration(minutes: 2);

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

  /// A playable address for [streamId] on server [serverIndex] (0 = main),
  /// with a token that still has a couple of minutes ahead of it. Reloads
  /// the catalogue when the one in hand is too old.
  Future<NorthliveServer?> urlFor(String streamId,
      {int serverIndex = 0}) async {
    NorthliveServer? pick(NorthliveCatalog? catalog) {
      final servers = catalog?.byStreamId(streamId)?.servers;
      if (servers == null || servers.isEmpty) return null;
      return servers[serverIndex % servers.length];
    }

    bool fresh(NorthliveServer? s) {
      final exp = s?.expiresAt;
      return s != null &&
          (exp == null || exp.isAfter(DateTime.now().add(_tokenMargin)));
    }

    var server = pick(state.valueOrNull);
    if (!fresh(server)) {
      await refresh();
      server = pick(state.valueOrNull);
    }
    return server;
  }
}

final northliveCatalogProvider =
    AsyncNotifierProvider<NorthliveCatalogNotifier, NorthliveCatalog>(
  NorthliveCatalogNotifier.new,
);
