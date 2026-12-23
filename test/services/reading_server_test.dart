import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/services/reading_server.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

http.Response healthy() => http.Response('ok\nversion: 1\n', 200);

String sync(List<Map<String, int>> progress) => jsonEncode({
      'server_time': 1700000000000,
      'progress': [
        for (final p in progress)
          {'comic_id': 'a', 'current_page': p['c'], 'total_pages': p['t']},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every real request with 400.
  setUpAll(() => HttpOverrides.global = null);

  group('normalizeReadingUrl', () {
    test('adds http and drops a trailing slash', () {
      expect(normalizeReadingUrl('homelab:8080'), 'http://homelab:8080');
      expect(normalizeReadingUrl(' http://homelab:8080/ '), 'http://homelab:8080');
      expect(normalizeReadingUrl('https://x.y/comics/'), 'https://x.y/comics');
    });

    test('IPv6 and upper-case hosts work', () {
      expect(normalizeReadingUrl('[::1]:8080'), 'http://[::1]:8080');
      expect(normalizeReadingUrl('http://[fe80::1]:8080/'), 'http://[fe80::1]:8080');
      expect(normalizeReadingUrl('HTTP://NAS.Local:8080/'), 'http://nas.local:8080');
      expect(normalizeReadingUrl('http://x:65535'), 'http://x:65535');
    });

    test('refuses what cannot be used', () {
      for (final bad in [
        '',
        '  ',
        'ftp://x',
        'http://me:pw@x',
        'http://x?a=1',
        'http://x?',
        'http://x#top',
        'http://',
        'http://x@y',
        'http://x/a@b',
        'http://x/a%40b',
        'http://x/a%3fb',
        'http://x/a%3Fb',
        'http://x/a%23b',
        'http://x/a%23B',
        r'http://x\y',
        'http://x/a b',
        'http://x y',
        'http://x:0',
        'http://x:65536',
        'http://x:99999',
      ]) {
        expect(normalizeReadingUrl(bad), isNull, reason: bad);
      }
    });
  });

  group('checkReadingServer', () {
    test('a good server: /healthz without login, then /sync with it', () async {
      final seen = <http.BaseRequest>[];
      final client = MockClient((req) async {
        seen.add(req);
        if (req.url.path == '/healthz') return healthy();
        return http.Response(
            sync([
              {'c': 10, 't': 10},
              {'c': 3, 't': 10},
              {'c': 22, 't': 22},
            ]),
            200);
      });
      final r = await checkReadingServer(client, 'http://nas:8080', 'pw');
      expect(r.problem, isNull);
      expect(r.issuesRead, 2);
      expect(seen.map((q) => q.url.toString()),
          ['http://nas:8080/healthz', 'http://nas:8080/sync?since=0']);
      expect(seen[0].headers['Authorization'], isNull);
      expect(seen[1].headers['Authorization'],
          'Basic ${base64.encode(utf8.encode('lcs:pw'))}');
      expect(seen[1].headers['X-Device-ID'], 'claude-lcs');
      expect(seen[1].headers['X-Device-Name'], 'Claude (LCS)');
      expect(seen.every((q) => q is http.Request && !q.followRedirects), isTrue);
    });

    test('a path in the address is kept', () async {
      final seen = <String>[];
      final client = MockClient((req) async {
        seen.add(req.url.toString());
        return req.url.path.endsWith('/healthz')
            ? healthy()
            : http.Response(sync([]), 200);
      });
      final r = await checkReadingServer(client, 'https://x.y/comics', 'pw');
      expect(r.issuesRead, 0);
      expect(seen, ['https://x.y/comics/healthz', 'https://x.y/comics/sync?since=0']);
    });

    test('401 on /sync is a refused password', () async {
      final client = MockClient((req) async =>
          req.url.path == '/healthz' ? healthy() : http.Response('no', 401));
      expect((await checkReadingServer(client, 'http://nas', 'pw')).problem,
          ReadingProblem.password);
    });

    test('500 and above is unreachable, on either request', () async {
      for (final code in [500, 502, 503]) {
        final onHealth =
            MockClient((req) async => http.Response('down', code));
        expect((await checkReadingServer(onHealth, 'http://nas', 'pw')).problem,
            ReadingProblem.unreachable);
        final onSync = MockClient((req) async =>
            req.url.path == '/healthz' ? healthy() : http.Response('x', code));
        expect((await checkReadingServer(onSync, 'http://nas', 'pw')).problem,
            ReadingProblem.unreachable);
      }
    });

    test('not a comic server, and the password is not sent', () async {
      final answers = <http.Response>[
        http.Response('<html>hi</html>', 200),
        http.Response('', 404),
        http.Response('', 302, headers: {'location': 'http://other/'}),
      ];
      for (final answer in answers) {
        final seen = <http.BaseRequest>[];
        final client = MockClient((req) async {
          seen.add(req);
          return answer;
        });
        final r = await checkReadingServer(client, 'http://nas', 'pw');
        expect(r.problem, ReadingProblem.notComics, reason: '${answer.statusCode}');
        expect(seen.map((q) => q.url.path), ['/healthz']);
        expect(seen.single.headers['Authorization'], isNull);
      }
    });

    test('older and newer /healthz bodies both pass', () async {
      for (final body in [
        'ok\nlast_scan: none since start\nwriteback_errors: 0\n',
        'ok\nversion: 1\ncapabilities: x\nlast_scan: none since start\nwriteback_errors: 0\n',
      ]) {
        final client = MockClient((req) async => req.url.path == '/healthz'
            ? http.Response(body, 200)
            : http.Response(sync([]), 200));
        final r = await checkReadingServer(client, 'http://nas', 'pw');
        expect(r.problem, isNull, reason: body);
      }
    });

    test('a plain ok on /healthz is not a comic server', () async {
      for (final body in ['ok', 'ok\n', 'ok\nsomething else\n', 'okay\nversion: 1']) {
        final seen = <String>[];
        final client = MockClient((req) async {
          seen.add(req.url.path);
          return http.Response(body, 200);
        });
        final r = await checkReadingServer(client, 'http://nas', 'pw');
        expect(r.problem, ReadingProblem.notComics, reason: body);
        expect(seen, ['/healthz']);
      }
    });

    test('/sync that is not a comic server answers is notComics', () async {
      for (final body in [
        '<html>hi</html>',
        '{}',
        '{"server_time":"x"}',
        '{"server_time":0}',
        '{"server_time":1.5}',
        '[1]',
      ]) {
        final client = MockClient((req) async =>
            req.url.path == '/healthz' ? healthy() : http.Response(body, 200));
        expect((await checkReadingServer(client, 'http://nas', 'pw')).problem,
            ReadingProblem.notComics,
            reason: body);
      }
      final redirect = MockClient((req) async => req.url.path == '/healthz'
          ? healthy()
          : http.Response('', 302, headers: {'location': 'http://other/'}));
      expect((await checkReadingServer(redirect, 'http://nas', 'pw')).problem,
          ReadingProblem.notComics);
    });

    test('silence on /healthz is unreachable after the limit', () async {
      final never = Completer<http.Response>();
      final client = MockClient((req) => never.future);
      final r = await checkReadingServer(client, 'http://nas', 'pw',
          healthLimit: const Duration(milliseconds: 20));
      expect(r.problem, ReadingProblem.unreachable);
    });

    test('silence on /sync is unreachable after its own limit', () async {
      final never = Completer<http.Response>();
      final client = MockClient(
          (req) => req.url.path == '/healthz' ? Future.value(healthy()) : never.future);
      final r = await checkReadingServer(client, 'http://nas', 'pw',
          syncLimit: const Duration(milliseconds: 20));
      expect(r.problem, ReadingProblem.unreachable);
    });

    test('a refused connection is unreachable, without the password in it',
        () async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      final client = IOClient();
      addTearDown(client.close);
      final r =
          await checkReadingServer(client, 'http://127.0.0.1:$port', 'secret-pw');
      expect(r.problem, ReadingProblem.unreachable);
      expect('${r.issuesRead} ${r.problem}', isNot(contains('secret-pw')));
    });

    test('closing the client ends the check at once, quietly', () async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => s.close(force: true));
      s.listen((_) {}); // accepts, never answers
      final client = IOClient();
      final check = checkReadingServer(client, 'http://127.0.0.1:${s.port}', 'pw');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      client.close();
      final r = await check.timeout(const Duration(seconds: 3));
      expect(r.problem, ReadingProblem.unreachable);
      // Closed before it starts, too.
      final late = await checkReadingServer(client, 'http://127.0.0.1:${s.port}', 'pw');
      expect(late.problem, ReadingProblem.unreachable);
    });
  });

  group('MacServer reading server channel', () {
    const channel = MethodChannel('app.spinrack/server');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('readingServer() reads the status map', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readingServer');
        return {'url': 'http://nas:8080', 'issuesRead': 12, 'lastUsed': 1797933600000};
      });
      final s = await MacServer().readingServer();
      expect(s.url, 'http://nas:8080');
      expect(s.issuesRead, 12);
      expect(s.lastUsed, DateTime.fromMillisecondsSinceEpoch(1797933600000));
      expect(s.passwordReadable, isTrue);
      messenger.setMockMethodCallHandler(channel,
          (call) async => {'url': 'http://nas:8080', 'passwordReadable': false});
      expect((await MacServer().readingServer()).passwordReadable, isFalse);
      messenger.setMockMethodCallHandler(channel, (call) async => <Object?, Object?>{});
      final none = await MacServer().readingServer();
      expect((none.url, none.issuesRead, none.lastUsed), (null, null, null));
    });

    test('set and remove pass their arguments; a refusal is an error', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final mac = MacServer();
      await mac.setReadingServer('http://nas:8080', 'pw', 12);
      await mac.removeReadingServer();
      expect(calls.map((c) => c.method), ['setReadingServer', 'removeReadingServer']);
      expect(calls[0].arguments,
          {'url': 'http://nas:8080', 'password': 'pw', 'issuesRead': 12});
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'keychain', message: 'could not save');
      });
      await expectLater(mac.setReadingServer('http://nas', 'pw', 1),
          throwsA(isA<PlatformException>()));
      await expectLater(
          mac.removeReadingServer(), throwsA(isA<PlatformException>()));
      await expectLater(mac.connectClaude(), throwsA(isA<PlatformException>()));
    });
  });
}
