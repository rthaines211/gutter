import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/stats_summary.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/read_tab_provider.dart';
import 'package:comic_reader_app/providers/review_provider.dart';
import 'package:comic_reader_app/providers/stats_provider.dart';
import 'package:comic_reader_app/screens/read_screen.dart';

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

StatsSummary _week(int issues, int seconds) => StatsSummary.fromJson({
      'all_time': <String, dynamic>{},
      'this_week': {'issues_finished': issues, 'time_read_s': seconds},
      'this_month': <String, dynamic>{},
    });

Future<ProviderContainer> _pump(WidgetTester t,
    {int review = 0, StatsSummary? stats}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  t.view.physicalSize = const Size(1280, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      connectivityProvider.overrideWith(_Online.new),
      isCustomSourceProvider.overrideWithValue(true),
      reviewCountProvider.overrideWithValue(review),
      statsSummaryProvider.overrideWith((ref) async => stats ?? _week(0, 0)),
      readTabProvider.overrideWith((ref) => Stream.value(
          const ReadTabData(continueReading: [], recentSeries: []))),
    ],
    child: const MaterialApp(home: ReadScreen()),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  return ProviderScope.containerOf(t.element(find.byType(ReadScreen)));
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  testWidgets('inbox card with count', (t) async {
    final c = await _pump(t, review: 12);
    expect(find.text('12 series need a look'), findsOneWidget);
    await t.tap(find.text('Review ▸'));
    await t.pump();
    expect(c.read(navigationProvider), NavDestination.review);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no inbox card at zero', (t) async {
    await _pump(t);
    expect(find.textContaining('need a look'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('week card formats time', (t) async {
    await _pump(t, stats: _week(9, 11400));
    expect(find.text('This week: 9 issues · 3h 10m'), findsOneWidget);
    expect(find.text('Recap ▸'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('week card under an hour', (t) async {
    await _pump(t, stats: _week(1, 2700));
    expect(find.text('This week: 1 issue · 45m'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no cards off desktop', (t) async {
    isMac = false;
    await _pump(t, review: 12, stats: _week(9, 11400));
    expect(find.textContaining('need a look'), findsNothing);
    expect(find.textContaining('This week:'), findsNothing);
    expect(find.text('Read'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('title is Home on desktop', (t) async {
    await _pump(t);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Read'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
