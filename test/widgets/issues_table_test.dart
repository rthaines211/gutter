import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/queue_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/widgets/issues_table.dart';

import '../screens/mac_first_run_fakes.dart';

SeriesIssue _issue(String? n, String title) => SeriesIssue(
      id: 'c${n ?? 'x'}',
      name: 'Saga ${(n ?? 'x').padLeft(3, '0')}.cbz',
      number: n,
      coverUrl: '',
      status: 'unread',
      title: title,
      totalPages: 20,
    );

final _issues = [
  _issue('1', 'Echo'),
  _issue('2', 'Delta'),
  _issue('10', 'Alpha'),
  _issue('1.5', 'Bravo'),
  _issue(null, 'Charlie'),
];

class _Reveals extends FakeMacServer {
  _Reveals() : super(macStatus());
  final revealed = <String>[];
  @override
  Future<void> revealInFinder(String path) async => revealed.add(path);
}

final _marked = <(String, bool)>[];
Future<void> _marker({
  required WidgetRef ref,
  required SeriesIssue issue,
  required String seriesId,
  required bool read,
}) async =>
    _marked.add((issue.id, read));

ServerSource _source(String url) => ServerSource(
    id: 'x', name: 'x', type: SourceType.custom, baseUrl: url, authType: AuthType.basic);

Future<_Reveals> _pump(WidgetTester t, {String url = 'http://127.0.0.1:18081'}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final mac = _Reveals();
  t.view.physicalSize = const Size(1280, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_source(url)),
      macServerClientProvider.overrideWithValue(mac),
      queuesProvider.overrideWith((ref) => Stream.value(const [])),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: IssuesTable(
          seriesId: 's1',
          issues: _issues,
          folderPath: '/lib/Saga',
          markIssueOverride: _marker,
        ),
      ),
    ),
  ));
  await t.pump();
  return mac;
}

/// The titles of the rows, top to bottom.
List<String> _order(WidgetTester t) {
  final rows = t.widgetList<Container>(find.byWidgetPredicate(
      (w) => w is Container && w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('issue-row-')));
  return [
    for (final r in rows)
      t.widget<Text>(find.descendant(of: find.byWidget(r), matching: find.byType(Text)).at(1)).data!
  ];
}

Color? _rowColor(WidgetTester t, String id) =>
    t.widget<Container>(find.byKey(ValueKey('issue-row-$id'))).color;

Future<void> _rightClick(WidgetTester t, Finder f) async {
  final g = await t.startGesture(t.getCenter(f),
      kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await g.up();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(_marked.clear);

  test('natural number compare', () {
    expect(compareIssueNumbers('2', '10'), lessThan(0));
    expect(compareIssueNumbers('1.5', '2'), lessThan(0));
    expect(compareIssueNumbers('1', '1.5'), lessThan(0));
  });

  testWidgets('default sort is natural number', (t) async {
    await _pump(t);
    expect(_order(t), ['Echo', 'Bravo', 'Delta', 'Alpha', 'Charlie']);
  });

  testWidgets('header click reverses', (t) async {
    await _pump(t);
    await t.tap(find.text('#'));
    await t.pump();
    expect(_order(t), ['Alpha', 'Delta', 'Bravo', 'Echo', 'Charlie']);
    await t.tap(find.text('Title'));
    await t.pump();
    expect(_order(t), ['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo']);
  });

  testWidgets('selection survives sort', (t) async {
    await _pump(t);
    await t.tap(find.text('Alpha'));
    await t.pump();
    final selected = _rowColor(t, 'c10');
    expect(selected, isNot(_rowColor(t, 'c2')));
    await t.tap(find.text('Title'));
    await t.pump();
    expect(_order(t).first, 'Alpha');
    expect(_rowColor(t, 'c10'), selected);
    await t.pump(kDoubleTapTimeout); // let the row's double-tap timer lapse
  });

  testWidgets('mark read applies to every selected issue', (t) async {
    await _pump(t);
    await t.tap(find.text('Echo'));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.tap(find.text('Delta'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    await _rightClick(t, find.text('Bravo'));
    await t.tap(find.text('Mark as Read'));
    await t.pump();
    expect(_marked.toSet(), {('c1', true), ('c1.5', true), ('c2', true)});
  });

  testWidgets('right-click on an unselected row acts on that row', (t) async {
    await _pump(t);
    await t.tap(find.text('Echo'));
    await t.pump();
    await _rightClick(t, find.text('Alpha'));
    await t.tap(find.text('Mark as Unread'));
    await t.pump();
    expect(_marked, [('c10', false)]);
  });

  testWidgets('cmd-A selects all', (t) async {
    await _pump(t);
    await t.tap(find.text('Echo'));
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    await _rightClick(t, find.text('Alpha'));
    await t.tap(find.text('Mark as Read'));
    await t.pump();
    expect(_marked.length, 5);
  });

  testWidgets('show in finder hidden for remote sources', (t) async {
    await _pump(t, url: 'https://lcs.example');
    await _rightClick(t, find.text('Alpha'));
    expect(find.text('Mark as Read'), findsOneWidget);
    expect(find.text('Show in Finder'), findsNothing);
  });

  testWidgets('show in finder reveals the file', (t) async {
    final mac = await _pump(t);
    await _rightClick(t, find.text('Echo'));
    await t.tap(find.text('Show in Finder'));
    await t.pump();
    expect(mac.revealed, ['/lib/Saga/Saga 001.cbz']);
  });
}
