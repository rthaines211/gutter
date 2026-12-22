import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:comic_reader_app/models/creator.dart';
import 'package:comic_reader_app/models/free_shelf.dart';
import 'package:comic_reader_app/providers/free_shelf_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/free_shelf_screen.dart';

const _book = FreeBook(
  id: 'young-romance-1',
  series: 'Young Romance',
  number: '1',
  year: 1947,
  publisher: 'Prize',
  blurb: "Simon and Kirby's first romance comic",
  download: 'https://getgutter.app/free/young-romance-1.cbz',
  credits: [
    Creator(role: 'scan', name: 'Rangerhouse'),
    Creator(role: 'edits', name: 'Yoc'),
  ],
  sourceName: 'Digital Comic Museum',
);

const _feed = FreeShelfFeed(
  schema: 1,
  title: 'Free classics',
  blurb: 'Golden Age comics in the public domain, free to keep.',
  sections: [
    FreeShelfSection(id: 'romance', title: 'Romance', books: [_book]),
  ],
);

Future<void> _pump(WidgetTester t,
    {bool welcome = true, http.Client? client}) async {
  t.view.physicalSize = const Size(900, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(prefs),
    freeShelfProvider.overrideWith((ref) async => _feed),
    if (client != null) freeShelfHttpProvider.overrideWithValue(client),
  ]);
  addTearDown(c.dispose);
  await t.pumpWidget(UncontrolledProviderScope(
      container: c, child: MaterialApp(home: FreeShelfScreen(welcome: welcome))));
  await t.pump();
  await t.pump();
}

/// Real file and HTTP work only moves on the real event loop.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 25)));
    await t.pump();
  }
}

void main() {
  testWidgets('first launch opens on the shelf, with server setup as a button',
      (t) async {
    await _pump(t);
    expect(find.text('Free classics'), findsOneWidget);
    expect(find.text('Romance'), findsOneWidget);
    expect(find.text('Young Romance #1'), findsWidgets);
    expect(find.text('Connect a server'), findsOneWidget);
    expect(find.text('Import comics from Files'), findsOneWidget);
    expect(find.text('Try a sample comic'), findsOneWidget);
  });

  testWidgets('pushed from More: an app bar, no server or import buttons',
      (t) async {
    await _pump(t, welcome: false);
    expect(find.widgetWithText(AppBar, 'Free classics'), findsOneWidget);
    expect(find.text('Connect a server'), findsNothing);
    expect(find.text('Import comics from Files'), findsNothing);
  });

  testWidgets('a book shows its scan credit and a Download button', (t) async {
    await _pump(t);
    await t.tap(find.text('Young Romance #1').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Prize · 1947'), findsOneWidget);
    expect(
        find.text('Scan: Rangerhouse · Edits: Yoc · via Digital Comic Museum'),
        findsOneWidget);
    expect(find.text('Download free'), findsOneWidget);
  });

  testWidgets('a failed download says so and stays on the book', (t) async {
    await _pump(t, client: MockClient((_) async => http.Response('', 404)));
    await t.tap(find.text('Young Romance #1').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Download free'));
    await _settle(t);
    expect(find.textContaining("Couldn't download Young Romance #1"),
        findsOneWidget);
    expect(find.text('Download free'), findsOneWidget);
  });

  testWidgets('Connect a server opens the server form', (t) async {
    await _pump(t);
    await t.tap(find.text('Connect a server'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.widgetWithText(AppBar, 'Add server'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Server address'), findsOneWidget);
  });
}
