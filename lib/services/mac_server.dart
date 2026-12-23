import 'dart:async';

import 'package:flutter/services.dart';

/// A comics folder the Mac app's server reads; [online] is false while its
/// share isn't mounted (the server then waits instead of starting).
class MacFolder {
  final String path;
  final bool online;
  final bool writable;

  /// Whether any comic file is in it at any depth; null while the Mac is
  /// still checking (or the folder is offline).
  final bool? hasComics;
  const MacFolder({
    required this.path,
    required this.online,
    this.writable = true,
    this.hasComics,
  });
}

/// The bundled server's state, as `ServerSupervisor.status()` reports it.
class MacServerStatus {
  final String state;
  final String detail;

  /// The port the server answers on (`activePort`; the saved one when it
  /// hasn't started).
  final int port;
  final String password;
  final List<String> urls;
  final List<MacFolder> folders;
  final int scanned, total;
  final bool launchAtLogin;
  final int? suggestedPort;

  /// Why comics can't be served: 'offline', 'port', 'crash' or 'other'; null
  /// when they can, or when the user stopped the server.
  final String? problem;

  /// The matching data file's path; null when matching is off.
  final String? matchingData;

  const MacServerStatus({
    required this.state,
    required this.detail,
    required this.port,
    required this.password,
    required this.urls,
    required this.folders,
    required this.scanned,
    required this.total,
    required this.launchAtLogin,
    required this.suggestedPort,
    this.problem,
    this.matchingData,
  });

  factory MacServerStatus.fromMap(Map<Object?, Object?> m) => MacServerStatus(
        state: m['state'] as String? ?? 'stopped',
        detail: m['detail'] as String? ?? '',
        port: (m['activePort'] ?? m['port']) as int? ?? 8081,
        password: m['password'] as String? ?? '',
        urls: [for (final u in m['urls'] as List? ?? const []) u as String],
        folders: [
          for (final f in m['folders'] as List? ?? const [])
            MacFolder(
              path: (f as Map)['path'] as String,
              online: f['online'] as bool? ?? false,
              writable: f['writable'] as bool? ?? true,
              hasComics: f['hasComics'] as bool?,
            ),
        ],
        scanned: m['scanned'] as int? ?? 0,
        total: m['total'] as int? ?? 0,
        launchAtLogin: m['launchAtLogin'] as bool? ?? false,
        suggestedPort: m['suggestedPort'] as int?,
        problem: m['problem'] as String?,
        matchingData: m['matchingData'] as String?,
      );

  String get localUrl => 'http://127.0.0.1:$port';
  bool get isUp => state == 'running' || state == 'scanning';
}

/// What the Mac has saved of the reading server Claude suggests from; the
/// password stays in the keychain. All null when none is saved.
class MacReadingServer {
  final String? url;
  final int? issuesRead;

  /// When Claude last used it.
  final DateTime? lastUsed;

  /// False when an address is saved but the keychain won't give its password.
  final bool passwordReadable;

  /// Whether Claude may add series to queues on it.
  final bool queuesAllowed;

  /// Whether Claude may save matches on it.
  final bool matchesAllowed;
  const MacReadingServer(
      {this.url,
      this.issuesRead,
      this.lastUsed,
      this.passwordReadable = true,
      this.queuesAllowed = false,
      this.matchesAllowed = false});

  factory MacReadingServer.fromMap(Map map) => MacReadingServer(
        url: map['url'] as String?,
        issuesRead: map['issuesRead'] as int?,
        lastUsed: map['lastUsed'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['lastUsed'] as int),
        passwordReadable: map['passwordReadable'] as bool? ?? true,
        queuesAllowed: map['queuesAllowed'] as bool? ?? false,
        matchesAllowed: map['matchesAllowed'] as bool? ?? false,
      );
}

/// The `app.spinrack/server` channel to `ServerChannel.swift`.
class MacServer {
  MacServer([this._channel = const MethodChannel('app.spinrack/server')]) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'status') {
        _changes.add(MacServerStatus.fromMap(call.arguments as Map));
      }
    });
  }

  final MethodChannel _channel;
  final _changes = StreamController<MacServerStatus>.broadcast();

  /// Every status the Swift side pushes (state, folders, scan progress).
  Stream<MacServerStatus> get changes => _changes.stream;

  /// Releases the channel's one handler; the instance is unusable after.
  void dispose() {
    _channel.setMethodCallHandler(null);
    _changes.close();
  }

  Future<MacServerStatus> status() async =>
      MacServerStatus.fromMap(await _channel.invokeMethod('status') as Map);

  /// Opens the folder picker; null when it's cancelled.
  Future<MacServerStatus?> addFolder() async {
    final m = await _channel.invokeMethod('addFolder');
    return m == null ? null : MacServerStatus.fromMap(m as Map);
  }

  Future<void> start() => _channel.invokeMethod('start');
  Future<void> stop() => _channel.invokeMethod('stop');
  Future<void> restart() => _channel.invokeMethod('restart');
  Future<void> retry() => _channel.invokeMethod('retry');
  Future<void> removeFolder(String path) =>
      _channel.invokeMethod('removeFolder', {'path': path});
  Future<void> setPort(int port) =>
      _channel.invokeMethod('setPort', {'port': port});
  Future<void> setPassword(String password) =>
      _channel.invokeMethod('setPassword', {'password': password});

  Future<void> setLaunchAtLogin(bool on) =>
      _channel.invokeMethod('setLaunchAtLogin', {'on': on});
  Future<void> showLogs() => _channel.invokeMethod('showLogs');

  /// Opens a file picker for the matching data; cancelling changes nothing.
  Future<void> chooseMatchingData() =>
      _channel.invokeMethod('chooseMatchingData');
  Future<void> clearMatchingData() =>
      _channel.invokeMethod('clearMatchingData');

  /// Puts a report on the clipboard, without the password or ComicVine key.
  Future<void> copyDiagnostics() => _channel.invokeMethod('copyDiagnostics');

  /// A PNG QR code of [text].
  Future<Uint8List> qrCode(String text) async =>
      (await _channel.invokeMethod<Uint8List>('qrCode', {'text': text}))!;

  /// Selects [path] in Finder, or opens its folder when the file is gone.
  Future<void> revealInFinder(String path) =>
      _channel.invokeMethod('revealInFinder', {'path': path});

  /// Saved in the keychain; empty deletes it. Restarts a running server.
  Future<void> setComicVineKey(String key) =>
      _channel.invokeMethod('setComicVineKey', {'key': key});
  Future<bool> hasComicVineKey() async =>
      await _channel.invokeMethod<bool>('hasComicVineKey') ?? false;

  Future<MacReadingServer> readingServer() async => MacReadingServer.fromMap(
      await _channel.invokeMethod('readingServer') as Map);

  /// [url] comes from `normalizeReadingUrl`. Throws a [PlatformException] if the
  /// keychain or the folder refused. After a failure the old server can still be
  /// listed without a working password; save again.
  Future<void> setReadingServer(String url, String password, int issuesRead) =>
      _channel.invokeMethod('setReadingServer',
          {'url': url, 'password': password, 'issuesRead': issuesRead});

  /// Throws a [PlatformException] if it couldn't all be removed; try again.
  Future<void> removeReadingServer() =>
      _channel.invokeMethod('removeReadingServer');

  /// Works at once, also for a Claude that is already open. A new address or
  /// [removeReadingServer] turns it off.
  Future<void> setQueuesAllowed(bool on) =>
      _channel.invokeMethod('setQueuesAllowed', {'on': on});

  /// Like [setQueuesAllowed], for saving matches.
  Future<void> setMatchesAllowed(bool on) =>
      _channel.invokeMethod('setMatchesAllowed', {'on': on});

  /// Adds the LCS reading server to Claude. Throws a [PlatformException] if Claude
  /// can't be set up (codes `noClaude`, `moveLCS`, `extension`).
  Future<void> connectClaude() => _channel.invokeMethod('connectClaude');

  /// Checks for a newer LCS, or shows the update already found.
  Future<void> checkForUpdates() => _channel.invokeMethod('checkForUpdates');

  /// Closes the window; the server keeps running.
  Future<void> closeWindow() => _channel.invokeMethod('closeWindow');

  /// Opens an https URL in the browser (others are ignored).
  Future<void> openUrl(String url) =>
      _channel.invokeMethod('openUrl', {'url': url});
}
