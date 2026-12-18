import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/services/transfer_server.dart';

void main() {
  test('private addresses and prefix', () {
    expect(TransferServer.isPrivate('192.168.1.34'), isTrue);
    expect(TransferServer.isPrivate('10.0.0.2'), isTrue);
    expect(TransferServer.isPrivate('172.20.1.1'), isTrue);
    expect(TransferServer.isPrivate('8.8.8.8'), isFalse);
    expect(TransferServer.prefixOf('192.168.1.34'), '192.168.1.');
  });

  test('what is typed on the other device', () {
    const own = '192.168.1.20';
    expect(TransferServer.target('34 4829', own),
        (host: '192.168.1.34', port: 8787, key: '4829'));
    expect(TransferServer.target('344829', own),
        (host: '192.168.1.34', port: 8787, key: '4829'));
    expect(TransferServer.target('2540007', own),
        (host: '192.168.1.254', port: 8787, key: '0007'));
    expect(TransferServer.target(' 34:41022-4829 ', own),
        (host: '192.168.1.34', port: 41022, key: '4829'));
    expect(TransferServer.target('10.0.0.7 4829', own),
        (host: '10.0.0.7', port: 8787, key: '4829'));
    expect(TransferServer.target('10.0.0.7:9000 4829', own),
        (host: '10.0.0.7', port: 9000, key: '4829'));
    expect(TransferServer.target('abc', own), isNull);
    expect(TransferServer.target('34', own), isNull);
    expect(TransferServer.target('34 4829', ''), isNull);
  });

  test('a backup served on the network is fetched, an upload is handed over',
      () async {
    // The real server binds 0.0.0.0: reachable on loopback in the test.
    final sender =
        await TransferServer.start(backup: () => '{"app":"xtremflow"}');
    if (sender == null) {
      markTestSkipped('no private network address on this machine');
      return;
    }
    String? received;
    try {
      final port = Uri.parse(sender.url).port;
      expect(sender.code, endsWith(' ${sender.key}'));
      expect(
          await TransferServer.fetch('127.0.0.1', port: port, key: sender.key),
          '{"app":"xtremflow"}');
    } finally {
      await sender.stop();
    }

    final receiver = await TransferServer.start(onUpload: (text) async {
      received = text;
      return null;
    });
    try {
      final port = Uri.parse(receiver!.url).port;
      final client = HttpClient();
      final request =
          await client.postUrl(Uri.parse('http://127.0.0.1:$port/upload?k=${receiver.key}'));
      request.write('{"app":"xtremflow","boxes":{}}');
      final response = await request.close();
      expect(response.statusCode, 200);
      await response.drain<void>();
      client.close();
      expect(received, '{"app":"xtremflow","boxes":{}}');
    } finally {
      await receiver?.stop();
    }
  });

  test('nothing is served without the key, and guessing locks the server',
      () async {
    final sender = await TransferServer.start(backup: () => 'secret');
    if (sender == null) {
      markTestSkipped('no private network address on this machine');
      return;
    }
    try {
      final port = Uri.parse(sender.url).port;
      final wrong = sender.key == '0000' ? '1111' : '0000';
      for (var i = 0; i < TransferServer.maxWrongKeys; i++) {
        await expectLater(
          TransferServer.fetch('127.0.0.1', port: port, key: wrong),
          throwsA(isA<HttpException>()),
        );
      }
      // Too many wrong keys: even the right one is refused now.
      await expectLater(
        TransferServer.fetch('127.0.0.1', port: port, key: sender.key),
        throwsA(isA<HttpException>()),
      );
    } finally {
      await sender.stop();
    }
  });
}
