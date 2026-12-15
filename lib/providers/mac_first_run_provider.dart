import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/platform.dart';
import '../services/mac_server.dart';
import 'mac_server_provider.dart';
import 'providers.dart';

const macFirstRunDonePref = 'mac_first_run_done';

/// Whether the Mac shows first run: null until the server's first status,
/// then true at a launch with no comics folders and no [macFirstRunDonePref].
/// Once true it stays true (folders get added during it) until [finish].
class MacFirstRunNotifier extends Notifier<bool?> {
  @override
  bool? build() {
    if (!isMac) return false;
    ref.listen<MacServerStatus?>(macServerProvider, (_, s) {
      if (state == null && s != null) state = _decide(s);
    });
    // ponytail: a status that never comes (channel broken) mustn't leave a
    // blank window; the normal launch path shows what the server says.
    final fallback = Timer(const Duration(seconds: 3), () {
      if (ref.mounted && state == null) state = false;
    });
    ref.onDispose(fallback.cancel);
    final s = ref.read(macServerProvider);
    return s == null ? null : _decide(s);
  }

  bool _decide(MacServerStatus s) =>
      ref.read(sharedPrefsProvider).getBool(macFirstRunDonePref) != true &&
      s.folders.isEmpty;

  void finish() {
    ref.read(sharedPrefsProvider).setBool(macFirstRunDonePref, true);
    state = false;
  }
}

final macFirstRunProvider =
    NotifierProvider<MacFirstRunNotifier, bool?>(MacFirstRunNotifier.new);
