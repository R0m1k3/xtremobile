import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// A small web page this device serves on the Wi-Fi for a few minutes, to
/// pass a backup to another device: nothing to install, it stops with the
/// screen that opened it.
///
/// * sending: the page offers the backup file, and `/xtremflow-sauvegarde.json`
///   is what another XtremFlow fetches;
/// * receiving: the page lets a phone's browser upload a backup file.
class TransferServer {
  TransferServer._(this._server, this.host, this.key);

  /// Wrong keys accepted before the server refuses everything: the key has
  /// only four digits, it must not be guessable by trying them all.
  static const int maxWrongKeys = 5;

  static const int port = 8787;
  static const String fileName = 'xtremflow-sauvegarde.json';

  /// Backups are a few kB; anything far bigger is not one.
  static const int maxUpload = 5 * 1024 * 1024;

  final HttpServer _server;

  /// This device's address on the Wi-Fi (`192.168.1.34`).
  final String host;

  /// Four random digits shown on this screen only: without them, another
  /// device of the Wi-Fi gets nothing and can send nothing.
  final String key;

  int _wrongKeys = 0;

  String get url => 'http://$host:${_server.port}/?k=$key';

  /// What is typed on the other device: the last number of [host] (and the
  /// port when the usual one was taken), then the key (`34 4829`,
  /// `34:41022 4829`).
  String get code {
    final last = host.split('.').last;
    return '${_server.port == port ? last : '$last:${_server.port}'} $key';
  }

  /// Where [typed] points, on the network of [ownHost]: `34 4829`,
  /// `344829`, `34:41022 4829` or `192.168.1.34 4829`; the last four digits
  /// are the key. Null when it is not an address followed by a key.
  static ({String host, int port, String key})? target(
    String typed,
    String ownHost,
  ) {
    final text = typed.trim();
    final m = RegExp(
      r'^((?:\d{1,3}\.){3})?(\d{1,3})(?::(\d{1,5}))?[\s-]*(\d{4})$',
    ).firstMatch(text);
    if (m == null) return null;
    final prefix = m[1] ?? prefixOf(ownHost);
    if (prefix.isEmpty) return null;
    return (
      host: '$prefix${m[2]}',
      port: m[3] == null ? port : int.parse(m[3]!),
      key: m[4]!,
    );
  }

  /// Starts serving [backup] (sending) or accepting files handed to
  /// [onUpload] (receiving). [onUpload] answers null when the file was taken,
  /// else the reason shown in the browser. Null when the device has no
  /// Wi-Fi address or the port cannot be opened.
  static Future<TransferServer?> start({
    String Function()? backup,
    Future<String?> Function(String text)? onUpload,
    void Function(String from)? onSent,
  }) async {
    final host = await localAddress();
    if (host == null) return null;
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } catch (_) {
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      } catch (_) {
        return null;
      }
    }
    final random = Random.secure();
    final key = List.generate(4, (_) => random.nextInt(10)).join();
    final transfer = TransferServer._(server, host, key);
    server.listen(
      (request) => transfer._handle(request, backup, onUpload, onSent),
      onError: (_) {},
    );
    return transfer;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(
    HttpRequest request,
    String Function()? backup,
    Future<String?> Function(String text)? onUpload,
    void Function(String from)? onSent,
  ) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      if (_wrongKeys >= maxWrongKeys ||
          request.uri.queryParameters['k'] != key) {
        _wrongKeys++;
        await request.drain<void>();
        response.statusCode = HttpStatus.forbidden;
        response.headers.contentType = ContentType.text;
        response.write(
          'Code manquant ou faux : scannez le QR code affiché sur l\'appareil.',
        );
      } else if (request.method == 'GET' && path == '/$fileName' && backup != null) {
        response.headers
          ..contentType = ContentType.json
          ..set('Content-Disposition', 'attachment; filename="$fileName"');
        response.write(backup());
        onSent?.call(request.connectionInfo?.remoteAddress.address ?? '');
      } else if (request.method == 'POST' &&
          path == '/upload' &&
          onUpload != null) {
        final bytes = <int>[];
        await for (final chunk in request) {
          bytes.addAll(chunk);
          if (bytes.length > maxUpload) break;
        }
        final problem = bytes.length > maxUpload
            ? 'Fichier trop gros : ce n\'est pas une sauvegarde XtremFlow.'
            : await onUpload(utf8.decode(bytes, allowMalformed: true));
        response.statusCode = problem == null ? 200 : 400;
        response.headers.contentType = ContentType.text;
        response.write(
          problem ?? 'Reçu. Confirmez sur l\'écran de l\'appareil.',
        );
      } else if (request.method == 'GET' && path == '/') {
        response.headers.contentType = ContentType.html;
        response.write(_page(sending: backup != null, key: key));
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      await response.close();
    }
  }

  /// The address of this device on the local network, Wi-Fi or Ethernet
  /// first; null without one.
  static Future<String?> localAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      String? fallback;
      for (final i in interfaces) {
        for (final a in i.addresses) {
          if (a.isLoopback || !isPrivate(a.address)) continue;
          final name = i.name.toLowerCase();
          if (name.startsWith('wlan') || name.startsWith('eth')) {
            return a.address;
          }
          fallback ??= a.address;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static bool isPrivate(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.contains(null)) return false;
    return p[0] == 10 ||
        (p[0] == 192 && p[1] == 168) ||
        (p[0] == 172 && p[1]! >= 16 && p[1]! <= 31);
  }

  /// `192.168.1.` for `192.168.1.34`: what the other device shares with us.
  static String prefixOf(String host) =>
      host.substring(0, host.lastIndexOf('.') + 1);

  /// The backup another device serves at [host], as text.
  static Future<String> fetch(
    String host, {
    int port = TransferServer.port,
    required String key,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request =
          await client.getUrl(Uri.parse('http://$host:$port/$fileName?k=$key'));
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        bytes.addAll(chunk);
        if (bytes.length > maxUpload) throw const HttpException('too big');
      }
      return utf8.decode(bytes);
    } finally {
      client.close(force: true);
    }
  }

  static String _page({required bool sending, required String key}) {
    final body = sending
        ? '''
<h1>Sauvegarde XtremFlow</h1>
<p>Favoris, listes, reprises et réglages de cet appareil (sans les mots de passe).</p>
<p><a class="btn" href="/$fileName?k=$key" download>Télécharger le fichier</a></p>
<p class="hint">Gardez-le : sur un autre appareil, Réglages → Recevoir, puis envoyez-lui ce fichier.</p>'''
        : '''
<h1>Envoyer une sauvegarde</h1>
<p>Choisissez un fichier <b>$fileName</b> enregistré auparavant.</p>
<p><input id="f" type="file" accept=".json,application/json"></p>
<p><button class="btn" onclick="send()">Envoyer à l'appareil</button></p>
<p id="r" class="hint"></p>
<script>
async function send(){
  const f=document.getElementById('f').files[0], r=document.getElementById('r');
  if(!f){r.textContent='Choisissez d\\'abord le fichier.';return;}
  r.textContent='Envoi…';
  try{const x=await fetch('/upload?k=$key',{method:'POST',body:await f.text()});
    r.textContent=await x.text();}catch(e){r.textContent='Appareil injoignable.';}
}
</script>''';
    return '''
<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>XtremFlow</title>
<style>
body{background:#101216;color:#ededed;font:17px/1.5 system-ui,sans-serif;margin:0;padding:32px 20px;max-width:560px}
h1{font-size:26px;font-weight:600;margin:0 0 12px}
.btn{display:inline-block;background:#e9e8e4;color:#111;border:0;border-radius:24px;padding:12px 22px;font:600 16px system-ui,sans-serif;text-decoration:none}
.hint{color:#a8a8ae;font-size:15px}
input{color:#ededed}
</style></head><body>$body</body></html>''';
  }
}
