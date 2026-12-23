import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// `homelab:8080` and `http://homelab:8080/` both give `http://homelab:8080`.
/// Null when the text can't be used: not http(s), no host, or a login, query or
/// fragment in it (the helper hides such addresses, so they must never be saved).
String? normalizeReadingUrl(String input) {
  var text = input.trim();
  // The helper hides any address with these, so none may be saved.
  if (text.isEmpty ||
      text.contains(RegExp(r'[?#@\\\s]|%40|%3f|%23', caseSensitive: false))) {
    return null;
  }
  if (!text.contains('://')) text = 'http://$text';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    return null;
  }
  return uri.replace(path: uri.path.replaceAll(RegExp(r'/+$'), '')).toString();
}

enum ReadingProblem { password, unreachable, notComics }

/// [problem] is null when the server answered as a comic server and took the
/// password; [issuesRead] is then the number of finished issues.
class ReadingCheck {
  final int? issuesRead;
  final ReadingProblem? problem;
  const ReadingCheck({this.issuesRead, this.problem});
}

const _unreachable = ReadingCheck(problem: ReadingProblem.unreachable);
const _notComics = ReadingCheck(problem: ReadingProblem.notComics);

/// Asks `/healthz` (open, no login) and then `/sync?since=0` with the login, so
/// the password only goes to something that answered as a comic server.
/// The caller makes a client for each check and closes it when the check ends,
/// whatever the answer: a time limit stops the wait, not the request.
/// Never throws: every transport error, and a [client] closed to cancel the
/// check (before or during it), end it with `unreachable`. A caller that
/// cancelled ignores the answer. Nothing from the password reaches an error.
/// The limits are 10 s for `/healthz` and 4 min for `/sync`.
Future<ReadingCheck> checkReadingServer(
  http.Client client,
  String url,
  String password, {
  @visibleForTesting Duration healthLimit = const Duration(seconds: 10),
  @visibleForTesting Duration syncLimit = const Duration(minutes: 4),
}) async {
  Future<http.Response> get(String path, Duration limit, {bool login = false}) =>
      (() async {
        final req = http.Request('GET', Uri.parse('$url$path'))
          ..followRedirects = false;
        if (login) {
          req.headers['Authorization'] =
              'Basic ${base64.encode(utf8.encode('lcs:$password'))}';
          req.headers['X-Device-ID'] = 'claude-lcs';
          req.headers['X-Device-Name'] = 'Claude (LCS)';
        }
        return http.Response.fromStream(await client.send(req));
      })()
          .timeout(limit);

  try {
    final health = await get('/healthz', healthLimit);
    if (health.statusCode >= 500) return _unreachable;
    // `ok` alone is any program's; the status lines follow (`version:` only since
    // 2026-12-14, so an older server is known by `last_scan:` and `writeback_errors:`).
    final lines = health.body.split('\n').map((l) => l.trimRight()).toList();
    if (health.statusCode != 200 ||
        lines.first != 'ok' ||
        !lines.skip(1).any((l) => RegExp('^(version|last_scan|writeback_errors):').hasMatch(l))) {
      return _notComics;
    }
    final res = await get('/sync?since=0', syncLimit, login: true);
    if (res.statusCode == 401) {
      return const ReadingCheck(problem: ReadingProblem.password);
    }
    if (res.statusCode >= 500) return _unreachable;
    if (res.statusCode != 200) return _notComics;
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (body is! Map || body['server_time'] is! int || (body['server_time'] as int) <= 0) return _notComics;
    final progress = body['progress'];
    var read = 0;
    if (progress is List) {
      for (final p in progress) {
        if (p is Map &&
            p['current_page'] is int &&
            p['total_pages'] is int &&
            p['current_page'] >= p['total_pages']) {
          read++;
        }
      }
    }
    return ReadingCheck(issuesRead: read);
  } on FormatException {
    return _notComics;
  } catch (_) {
    // ponytail: no detail kept; a transport error can quote the request.
    return _unreachable;
  }
}
