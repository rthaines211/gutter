import 'dart:async';

import 'package:flutter/services.dart';

/// A comics folder the Mac app's server reads; [online] is false while its
/// share isn't mounted (the server then waits instead of starting).
class MacFolder {
  final String path;
  final bool online;
  const MacFolder({required this.path, required this.online});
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
            ),
        ],
        scanned: m['scanned'] as int? ?? 0,
        total: m['total'] as int? ?? 0,
        launchAtLogin: m['launchAtLogin'] as bool? ?? false,
        suggestedPort: m['suggestedPort'] as int?,
      );

  String get localUrl => 'http://127.0.0.1:$port';
  bool get isUp => state == 'running' || state == 'scanning';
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
}
