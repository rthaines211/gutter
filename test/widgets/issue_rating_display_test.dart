import 'dart:io';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/rating_provider.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:comic_reader_app/widgets/issue_list_view.dart';
import 'package:comic_reader_app/widgets/series_action_sheet.dart';
import 'package:comic_reader_app/widgets/star_rating.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _issue = SeriesIssue(
  id: 'c1', name: 'Saga 1.cbz', number: '1', coverUrl: '',
  status: 'unread', totalPages: 22,
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('seriesRatingLabel', () {
    expect(seriesRatingLabel([5, 4, 4]), '★ 4.3 · 3 rated');
    expect(seriesRatingLabel([]), isNull);
  });

  testWidgets('row shows stars; action sheet Rate edits and clears', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    t.view.physicalSize = const Size(800, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // CachedNetworkImage asks for a cache dir.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => Directory.systemTemp.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = MirrorDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await t.runAsync(() => db.setRatingLocal('c1', 3, DateTime.now()));
    await t.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        syncEngineProvider.overrideWithValue(null),
        mirrorDbProvider.overrideWithValue(db),
        issueCoverPathsProvider.overrideWith((ref) => Stream.value(const <String, String>{})),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Column(children: [
              SizedBox(
                height: 80,
                child: IssueListRow(
                  issue: _issue, serverUrl: 'http://x', seriesId: 's',
                  seriesName: 'Saga', accent: Colors.red,
                  onTap: () {}, onLongPress: () {},
                ),
              ),
              TextButton(
                onPressed: () => showIssueActionSheet(
                    context: context, ref: ref, issue: _issue,
                    seriesId: 's', accent: Colors.red),
                child: const Text('sheet'),
              ),
            ]),
          ),
        ),
      ),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    expect(find.byKey(const Key('issue_rating_c1')), findsOneWidget);

    await t.tap(find.text('sheet'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Rate'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(StarRating), findsOneWidget);
    await t.tap(find.text('Clear'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('issue_rating_c1')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 10)); // drift's close timer
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
