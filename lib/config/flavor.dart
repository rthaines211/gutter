/// Which app this build is: the App Store app (the default) or the owner's
/// personal build, which `make ipad` marks with `--dart-define=FLAVOR=personal`.
/// Store hides the personal-only features (push, Claude, Review, Remote,
/// labeller, Creators) and ships no default server. Mutable so tests can flip
/// it (only tests assign it); `test/flutter_test_config.dart` runs the suite
/// as personal.
bool isStore = const String.fromEnvironment('FLAVOR') != 'personal';

/// Both builds are called SpinRack (the personal build was Longbox until
/// 1.0.9). The bundle ids still tell them apart.
String get appName => 'SpinRack';

/// The name as the wordmark beside the mark, written as is (capital S and R),
/// never all caps.
String get wordmarkText => appName;
