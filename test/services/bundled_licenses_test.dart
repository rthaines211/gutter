import 'dart:io';

import 'package:comic_reader_app/services/bundled_licenses.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one entry per section, named by its header', () async {
    final dir = Directory.systemTemp.createTempSync('licenses');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/bundled-licenses.txt')
      ..writeAsStringSync('=== LCS server\nAGPL text\n\nmore === text\n'
          '=== unarr\nLGPL text\n');
    final entries = await bundledLicenses(file).toList();
    expect(entries.map((e) => e.packages.single), ['LCS server', 'unarr']);
    expect(entries.first.paragraphs.map((p) => p.text),
        ['AGPL text', 'more === text']);
  });

  test('a build without the file adds nothing', () async {
    expect(await bundledLicenses(File('/nonexistent')).toList(), isEmpty);
  });
}
