import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/platform.dart';
import '../models/server_source.dart';
import '../services/mac_server.dart';
import 'providers.dart';
import 'source_provider.dart';

/// The Basic username the Mac app's server is reached with (any name works;
/// the password is what the server checks).
const macServerUsername = 'spinrack';

/// [own] pointed at the running server, or null when it already is.
ServerSource? followLocalServer(ServerSource own, MacServerStatus status) {
  final next = ServerSource(
    id: own.id,
    name: own.name,
    type: SourceType.custom,
    baseUrl: status.localUrl,
    authType: AuthType.basic,
    username: macServerUsername,
    password: status.password,
    isDefault: own.isDefault,
  );
  final same = own.type == next.type &&
      own.baseUrl == next.baseUrl &&
      own.authType == next.authType &&
      own.username == next.username &&
      own.password == next.password;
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

/// The bundled server's status on macOS (null elsewhere). LCS shows only its
/// own server: the first status selects that source, and while the server is up
/// the source follows its port and password (it has no login otherwise, see
/// [withoutLogin]). Other saved servers are never
/// changed or removed.
class MacServerNotifier extends Notifier<MacServerStatus?> {
  @override
  MacServerStatus? build() {
    if (!isMac) return null;
    final server = ref.watch(macServerClientProvider);
    final sub = server.changes.listen(_apply);
    ref.onDispose(sub.cancel);
    // Every change is pushed, so once one has come this answer is older: at launch
    // it can arrive late and leave the screen on "Starting".
    unawaited(server.status().then((s) {
      if (ref.mounted && state == null) _apply(s);
    }, onError: (Object e) {
      debugPrint('mac server status failed: $e');
    }));
    return null;
  }

  void _apply(MacServerStatus status) {
    if (!ref.mounted) return;
    state = status;
    final own = _ownSource();
    if (!status.isUp) {
      if (own.authType != AuthType.none) {
        ref.read(sourceListProvider.notifier).edit(own.id, withoutLogin(own));
      }
      return;
    }
    final next = followLocalServer(own, status);
    if (next != null) {
      ref.read(sourceListProvider.notifier).edit(own.id, next);
    }
  }

  /// This Mac's own source, selected; added (with no address yet) when the
  /// saved ones are all other servers.
  ServerSource _ownSource() {
    final prefs = ref.read(sharedPrefsProvider);
    final sources = ref.read(sourceListProvider);
    final savedId = prefs.getString(macOwnSourcePref);
    var own = findMacOwnSource(sources, savedId);
    if (own == null) {
      own = ServerSource(
        id: generateSourceId(),
        name: 'This Mac',
        type: SourceType.custom,
        baseUrl: '',
        authType: AuthType.none,
      );
      ref.read(sourceListProvider.notifier).add(own);
    }
    if (savedId != own.id) prefs.setString(macOwnSourcePref, own.id);
    if (ref.read(activeSourceProvider).id != own.id) {
      ref.read(activeSourceIdProvider.notifier).select(own.id);
    }
    return own;
  }
}

final macServerProvider =
    NotifierProvider<MacServerNotifier, MacServerStatus?>(MacServerNotifier.new);
