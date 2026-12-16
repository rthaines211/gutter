import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/platform.dart';
import '../models/reader_settings.dart';
import 'providers.dart';

const _prefsKey = 'reader_series_direction';

/// Per-series reading direction ('ltr' | 'rtl') over the global setting.
/// Kept on the device (the server has no column for it); the Mac only.
class SeriesDirectionNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    final raw = ref.watch(sharedPrefsProvider).getString(_prefsKey);
    if (raw == null) return const {};
    try {
      return (jsonDecode(raw) as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      return const {};
    }
  }

  Future<void> set(String seriesId, String direction) async {
    state = {...state, seriesId: direction};
    await ref.read(sharedPrefsProvider).setString(_prefsKey, jsonEncode(state));
  }
}

final seriesDirectionProvider =
    NotifierProvider<SeriesDirectionNotifier, Map<String, String>>(
        SeriesDirectionNotifier.new);

/// [s] with the series' own direction, when it has one (Mac only).
ReaderSettings effectiveReaderSettings(
    ReaderSettings s, String? seriesId, Map<String, String> overrides) {
  final d = seriesId == null ? null : overrides[seriesId];
  if (!isMac || d == null) return s;
  return s.copyWith(readingDirection: d);
}
