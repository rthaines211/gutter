import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/platform.dart';
import '../config/scheme.dart';
import 'providers.dart';

const _prefsKey = 'theme_scheme';

enum SchemeId {
  oledBlack,
  sepiaPaper;

  /// The dark theme is Ink on the Mac ([Scheme.macInk]), saved under the same
  /// name.
  Scheme get scheme => switch (this) {
        SchemeId.oledBlack => isMac ? Scheme.macInk : Scheme.oledBlack,
        SchemeId.sepiaPaper => Scheme.sepiaPaper,
      };
}

class SchemeNotifier extends Notifier<SchemeId> {
  @override
  SchemeId build() {
    final stored = ref.watch(sharedPrefsProvider).getString(_prefsKey);
    return SchemeId.values.firstWhere(
      (e) => e.name == stored,
      orElse: () => SchemeId.sepiaPaper,
    );
  }

  void select(SchemeId id) {
    state = id;
    ref.read(sharedPrefsProvider).setString(_prefsKey, id.name);
  }
}

final schemeProvider =
    NotifierProvider<SchemeNotifier, SchemeId>(SchemeNotifier.new);
