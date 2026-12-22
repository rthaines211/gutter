import 'dart:async';

import 'package:flutter/services.dart';
import 'package:comic_reader_app/services/mac_server.dart';

MacServerStatus macStatus({
  String state = 'stopped',
  List<MacFolder> folders = const [],
  List<String> urls = const [],
  int scanned = 0,
  int total = 0,
  String password = 'secret-pw',
}) =>
    MacServerStatus(
      state: state,
      detail: '',
      port: 18081,
      password: password,
      urls: urls,
      folders: folders,
      scanned: scanned,
      total: total,
      launchAtLogin: false,
      suggestedPort: null,
    );

/// A [MacServer] with no channel behind it: [push] stands in for Swift.
class FakeMacServer extends MacServer {
  FakeMacServer(this.current);

  MacServerStatus current;
  final _ctrl = StreamController<MacServerStatus>.broadcast();
  final removed = <String>[];
  final keys = <String>[];
  final launchAtLogin = <bool>[];

  /// Makes [setLaunchAtLogin] throw, as when macOS refuses the login item.
  bool refuseLogin = false;

  /// The next Add Folder… result.
  MacFolder? nextFolder;

  void push(MacServerStatus s) {
    current = s;
    _ctrl.add(s);
  }

  @override
  Stream<MacServerStatus> get changes => _ctrl.stream;

  @override
  void dispose() => _ctrl.close();

  @override
  Future<MacServerStatus> status() async => current;

  @override
  Future<MacServerStatus?> addFolder() async {
    final f = nextFolder;
    if (f == null) return null;
    push(macStatus(folders: [...current.folders, f]));
    return current;
  }

  @override
  Future<void> removeFolder(String path) async {
    removed.add(path);
    push(macStatus(
        folders: [for (final f in current.folders) if (f.path != path) f]));
  }

  @override
  Future<Uint8List> qrCode(String text) async => Uint8List.fromList(_png);

  @override
  Future<void> setComicVineKey(String key) async => keys.add(key);

  @override
  Future<void> setLaunchAtLogin(bool on) async {
    launchAtLogin.add(on);
    if (refuseLogin) throw PlatformException(code: 'setLaunchAtLogin');
  }

  @override
  Future<bool> hasComicVineKey() async => keys.isNotEmpty;

  @override
  Future<void> openUrl(String url) async {}
}

/// A 1×1 transparent PNG.
const _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];
