import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app is SpinRack. Longbox and Gutter-as-the-app-name must not come back
/// in user-visible strings. "Gutter server" (the server software) is fine.
void main() {
  // ponytail: one-line literals only; multi-line ''' strings aren't scanned.
  final literal = RegExp(r'''(?:'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*")''');
  // The SourceType label names the server, not the app (server_source.dart).
  const sourceLabel = "custom('Gutter')";
  final longbox = RegExp(r'\bLongbox\b');
  final gutter = RegExp(r'\bGutter\b');
  final serverForms = RegExp(r'Gutter[ -][Ss]erver|getgutter');
  final comment = RegExp(r'<!--[\s\S]*?-->');

  test('no user-visible Longbox or Gutter-as-app-name in lib/', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('//')) continue;
        for (final m in literal.allMatches(lines[i].replaceAll(sourceLabel, ''))) {
          final s = m.group(0)!;
          final bad = longbox.hasMatch(s) ||
              gutter.hasMatch(s.replaceAll(serverForms, ''));
          if (bad) offenders.add('${f.path}:${i + 1}: $s');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('native app names say SpinRack', () {
    final plist =
        File('ios/Runner/Info.plist').readAsStringSync().replaceAll(comment, '');
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync()
        .replaceAll(comment, '');
    expect(plist,
        contains(RegExp(r'<key>CFBundleName</key>\s*<string>SpinRack</string>')));
    for (final s in [plist, manifest]) {
      expect(longbox.hasMatch(s), isFalse);
      expect(gutter.hasMatch(s), isFalse);
    }
    expect(manifest, contains('android:label="SpinRack"'));
  });

  test('Makefile flavors are named SpinRack', () {
    final mk = File('Makefile').readAsStringSync();
    expect(mk, contains(RegExp(r'^personal_flavor = .*,SpinRack,', multiLine: true)));
    expect(mk, contains(RegExp(r'^store_flavor = .*,SpinRack,', multiLine: true)));
    expect(mk.contains('Longbox'), isFalse);
  });

  test('macOS product name is SpinRack', () {
    expect(File('macos/Runner/Configs/AppInfo.xcconfig').readAsStringSync(),
        contains('PRODUCT_NAME = SpinRack'));
  });
}
