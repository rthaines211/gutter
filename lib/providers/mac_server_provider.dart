import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/platform.dart';
import '../models/server_source.dart';
import '../services/mac_server.dart';
import 'source_provider.dart';

/// The Basic username the Mac app's server is reached with (any name works;
/// the password is what the server checks).
const macServerUsername = 'spinrack';

/// The default source to switch to so the app reads from its own server, or
/// null to leave [current] alone. Only a default with no server yet, or one
/// already pointing at this Mac's server, follows it: a server the user
/// typed is never overwritten.
ServerSource? adoptLocalServer(ServerSource current, MacServerStatus status) {
  final ours = current.baseUrl.isEmpty ||
      (current.type == SourceType.custom &&
          current.baseUrl.startsWith('http://127.0.0.1:'));
  if (!ours) return null;
  final next = ServerSource(
    id: current.id,
    name: current.name,
    type: SourceType.custom,
    baseUrl: status.localUrl,
    authType: AuthType.basic,
    username: macServerUsername,
    password: status.password,
    isDefault: current.isDefault,
  );
  final same = current.type == next.type &&
      current.baseUrl == next.baseUrl &&
      current.authType == next.authType &&
      current.username == next.username &&
      current.password == next.password;
  return same ? null : next;
}

/// The one [MacServer] the app uses: a channel has a single handler, so a
/// second instance would steal the Swift updates from this one. Everything
/// (settings UI included) reads this, never `MacServer()`.
final macServerClientProvider = Provider<MacServer>((ref) {
  final server = MacServer();
  ref.onDispose(server.dispose);
  return server;
});

/// The bundled server's status on macOS (null elsewhere). While it's up, the
/// default source follows it (see [adoptLocalServer]), so onboarding is
/// skipped and a port or password change carries over after the restart.
class MacServerNotifier extends Notifier<MacServerStatus?> {
  @override
  MacServerStatus? build() {
    if (!isMac) return null;
    final server = ref.watch(macServerClientProvider);
    final sub = server.changes.listen(_apply);
    ref.onDispose(sub.cancel);
    unawaited(server.status().then(_apply, onError: (Object e) {
      debugPrint('mac server status failed: $e');
    }));
    return null;
  }

  void _apply(MacServerStatus status) {
    if (!ref.mounted) return;
    state = status;
    if (!status.isUp) return;
    final sources = ref.read(sourceListProvider);
    final current = sources.where((s) => s.isDefault).firstOrNull;
    if (current == null) return;
    final next = adoptLocalServer(current, status);
    if (next != null) {
      ref.read(sourceListProvider.notifier).setDefaultServer(next);
    }
  }
}

final macServerProvider =
    NotifierProvider<MacServerNotifier, MacServerStatus?>(MacServerNotifier.new);
