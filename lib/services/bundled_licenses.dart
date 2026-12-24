import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// The licenses of what the Mac app bundles outside Flutter: its server, what
/// that is built from, and Sparkle. `macos/scripts/bundled-licenses.sh` writes
/// the file while building.
File bundledLicensesFile() => File(p.join(
    p.dirname(p.dirname(Platform.resolvedExecutable)),
    'Resources',
    'bundled-licenses.txt'));

/// One entry per `=== <name>` line in [text].
List<LicenseEntry> parseBundledLicenses(String text) => [
      for (final part in text.split(RegExp('^=== ', multiLine: true)).skip(1))
        LicenseEntryWithLineBreaks(
          [part.split('\n').first.trim()],
          part.substring(part.indexOf('\n') + 1).trim(),
        ),
    ];

/// For `LicenseRegistry.addLicense`; nothing when [file] is missing.
Stream<LicenseEntry> bundledLicenses(File file) async* {
  if (await file.exists()) {
    yield* Stream.fromIterable(parseBundledLicenses(await file.readAsString()));
  }
}
