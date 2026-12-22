import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/models/sync_response.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/providers/splash_covers_provider.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:comic_reader_app/widgets/spinrack_mark.dart';
import 'package:comic_reader_app/widgets/spinrack_splash.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _series(String id, String createdAt, List<String> issues) => {
      'id': id,
      'name': id,
      'updated_at': createdAt,
      'created_at': createdAt,
      'issues': [for (final i in issues) {'id': i, 'name': '$i.cbz'}],
    };

Map<String, dynamic> _progress(String comic, int page, int total, String at) => {
      'comic_id': comic,
      'current_page': page,
      'total_pages': total,
      'updated_at': at,
    };

Future<MirrorDatabase> _library() async {
  final db = MirrorDatabase(NativeDatabase.memory());
  await db.applySync(SyncResponse(
    serverTime: 1,
    series: [
      _series('old-read', '2026-01-01T00:00:00Z', ['a1']),
      _series('reading', '2026-01-02T00:00:00Z', ['b1', 'b2']),
      _series('new', '2026-03-01T00:00:00Z', ['c1']),
      _series('older', '2026-02-01T00:00:00Z', ['d1']),
      _series('reading-earlier', '2026-01-03T00:00:00Z', ['e1']),
      _series('just-read', '2026-01-04T00:00:00Z', ['f1']),
    ],
    progress: [
      _progress('a1', 20, 20, '2026-02-01T00:00:00Z'),
      _progress('b1', 22, 22, '2026-01-10T00:00:00Z'),
      _progress('b2', 4, 22, '2026-02-10T00:00:00Z'),
      _progress('e1', 1, 22, '2026-02-05T00:00:00Z'),
      _progress('f1', 22, 22, '2026-02-20T00:00:00Z'),
    ],
    seriesIds: const ['old-read', 'reading', 'new', 'older', 'reading-earlier', 'just-read'],
    progressIds: const ['a1', 'b1', 'b2', 'e1', 'f1'],
  ));
  return db;
}

/// A small solid image, made inside runAsync (toImage needs the engine).
Future<ui.Image> _image(WidgetTester t, Color color) async =>
    (await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(color, BlendMode.src);
      return recorder.endRecording().toImage(13, 20);
    }))!;

/// A solid grey PNG [width] wide and 1.5x as tall.
Uint8List _png(int width) {
  final height = (width * 1.5).round();
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0); // no filter
    raw.add(List.filled(width, 0x80));
  }
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [..._u32(data.length), ...body, ..._u32(_crc(body))];
  }
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ...chunk('IHDR', [..._u32(width), ..._u32(height), 8, 0, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(raw.takeBytes())),
    ...chunk('IEND', const []),
  ]);
}

List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];

int _crc(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

SpinRackPainter _painter(WidgetTester t) => t
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((c) => c.painter)
    .whereType<SpinRackPainter>()
    .single;

Future<void> _pumpSplash(WidgetTester t, List<Override> overrides) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await t.pumpWidget(ProviderScope(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs), ...overrides],
    child: const MaterialApp(home: SpinRackSplash(child: Text('home'))),
  ));
}

void main() {
  test('rack order: being read, then read before, then newest added', () async {
    final db = await _library();
    addTearDown(db.close);
    expect(await db.recentSeriesIds(), [
      'reading', // in progress, read Feb 10
      'reading-earlier', // in progress, read Feb 5
      'just-read', // finished, read Feb 20
      'old-read', // finished, read Feb 1
      'new', // never read, added Mar 1
      'older', // never read, added Feb 1
    ]);
    expect(await db.recentSeriesIds(limit: 2), ['reading', 'reading-earlier']);
  });

  test('covers fill the front of the rack first, middle shelf first', () {
    const mid = SpinRackPainter.accentShelf;
    expect(SpinRackPainter.coverSlots.take(6), [
      (mid, 0), (0, 0), (2, 0), // facing out
      (mid, 1), (0, 1), (2, 1), // one step round
    ]);
    // Every slot once.
    expect(SpinRackPainter.coverSlots.toSet().length, 30);
    expect(SpinRackPainter.coverSlots.length, splashCoverCount);
  });

  testWidgets('the painter draws covers at rest and mid-turn', (t) async {
    final covers = [
      await _image(t, const Color(0xFFFF0000)),
      await _image(t, const Color(0xFF00FF00)),
    ];
    for (final spin in [0.0, -0.37]) {
      await t.pumpWidget(Center(
        child: CustomPaint(
          size: const Size.square(400),
          painter: SpinRackPainter(
            accent: Colors.orange,
            rack: Colors.white,
            spin: spin,
            covers: covers,
            coverFade: 0.5,
          ),
        ),
      ));
      expect(t.takeException(), isNull);
    }
    const a = SpinRackPainter(accent: Colors.orange, rack: Colors.white);
    expect(a.shouldRepaint(SpinRackPainter(accent: Colors.orange, rack: Colors.white, covers: covers)), isTrue);
    expect(a.shouldRepaint(const SpinRackPainter(accent: Colors.orange, rack: Colors.white, coverFade: 0.5)), isTrue);
  });

  testWidgets('with covers saved, the rack spins and ends on them', (t) async {
    final covers = [await _image(t, const Color(0xFFFF0000))];
    await _pumpSplash(t, [splashCoversProvider.overrideWith((ref) async => covers)]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(_painter(t).covers, same(covers));
    expect(_painter(t).coverFade, 1); // came in with the comics

    // Last frame before the fade: stopped, still on the covers.
    await t.pump(SpinRackSplash.duration * 0.8);
    expect(_painter(t).spin, 0);
    expect(_painter(t).covers, same(covers));
    expect(_painter(t).coverFade, 1);
    await t.pump(SpinRackSplash.duration);
    await t.pump();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('no covers saved: the drawn comics and the icon ending', (t) async {
    await _pumpSplash(t, [splashCoversProvider.overrideWith((ref) async => const [])]);
    await t.pump(SpinRackSplash.duration * 0.8);
    expect(_painter(t).covers, isEmpty);
    expect(_painter(t).spin, 0);
    await t.pump(SpinRackSplash.duration);
  });

  testWidgets('covers that load late fade in over the drawn comics', (t) async {
    final covers = [await _image(t, const Color(0xFFFF0000))];
    final ready = <List<ui.Image>>[];
    await _pumpSplash(t, [
      splashCoversProvider.overrideWith((ref) async {
        while (ready.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        return ready.single;
      }),
    ]);
    await t.pump(SpinRackSplash.duration * 0.4);
    expect(_painter(t).covers, isEmpty);
    ready.add(covers);
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 60));
    final fade = _painter(t).coverFade;
    expect(_painter(t).covers, same(covers));
    expect(fade, inExclusiveRange(0, 1));
    await t.pump(SpinRackSplash.duration * 0.3);
    expect(_painter(t).coverFade, 1);
    await t.pump(SpinRackSplash.duration);
  });

  test('the provider reads saved covers, most relevant first', () async {
    final db = await _library();
    addTearDown(db.close);
    final docs = await Directory.systemTemp.createTemp('splash');
    addTearDown(() => docs.delete(recursive: true));
    const source = ServerSource(
        id: 'src', name: 'Gutter', type: SourceType.custom,
        baseUrl: 'https://g.example', authType: AuthType.none);

    // Covers saved for three series; 'new' has a broken file.
    final dir = Directory('${docs.path}/covers/src')..createSync(recursive: true);
    File('${dir.path}/older.jpg').writeAsBytesSync(_png(1));
    File('${dir.path}/reading.jpg').writeAsBytesSync(_png(400));
    File('${dir.path}/new.jpg').writeAsBytesSync([1, 2, 3]);

    final c = ProviderContainer(overrides: [
      docsDirProvider.overrideWith((ref) async => docs.path),
      activeSourceProvider.overrideWithValue(source),
      mirrorDbProvider.overrideWithValue(db),
    ]);
    addTearDown(c.dispose);
    final sub = c.listen(splashCoversProvider, (_, _) {});
    addTearDown(sub.close);
    final covers = await c.read(splashCoversProvider.future);
    // The broken file is skipped; 'reading' (in progress) comes first and
    // is scaled down to the rack's size, a small one is left as it is.
    expect(covers.map((i) => i.width), [splashCoverDecodeWidth, 1]);
  });

  test('the provider has nothing to show without a server', () async {
    final c = ProviderContainer(overrides: [
      docsDirProvider.overrideWith((ref) async => '/nowhere'),
      activeSourceProvider.overrideWithValue(const ServerSource(
          id: 'blank', name: '', type: SourceType.custom,
          baseUrl: '', authType: AuthType.none)),
    ]);
    addTearDown(c.dispose);
    final sub = c.listen(splashCoversProvider, (_, _) {});
    addTearDown(sub.close);
    expect(await c.read(splashCoversProvider.future), isEmpty);
  });
}
