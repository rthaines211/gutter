import 'package:comic_reader_app/models/reading_progress.dart';
import 'package:comic_reader_app/models/stats_summary.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/read_tab_provider.dart';
import 'package:comic_reader_app/screens/read_screen.dart';
import 'package:comic_reader_app/widgets/resume_hero_card.dart';
import 'package:comic_reader_app/widgets/resume_panel_card.dart';
import 'package:comic_reader_app/widgets/this_week_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

String _day(int ago) {
  final d = DateTime.now().subtract(Duration(days: ago));
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

final _stats = StatsSummary.fromJson({
  'all_time': <String, dynamic>{},
  'this_week': <String, dynamic>{},
  'this_month': <String, dynamic>{},
  'pages_per_day': [
    {'date': _day(1), 'pages': 4},
    {'date': _day(0), 'pages': 6},
  ],
});

const _hero = ReadingProgress(
    comicId: 'c1', currentPage: 26, totalPages: 52, issueName: 'Ghost Comics 002.cbz');

Future<void> _pump(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      connectivityProvider.overrideWith(_Online.new),
      isCustomSourceProvider.overrideWithValue(false),
      issueCoverPathsProvider.overrideWith((ref) => Stream.value(const {})),
      heroComicInfoProvider.overrideWith((ref, id) async => null),
      readTabProvider.overrideWith((ref) => Stream.value(ReadTabData(
          continueReading: [_hero], recentSeries: const [], stats: _stats))),
    ],
    child: const MaterialApp(home: ReadScreen()),
  ));
  for (var k = 0; k < 4; k++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('iPad: one-row resume card and a this-week chip', (t) async {
    await _pump(t, const Size(1024, 1366));
    expect(find.byType(ResumePanelCard), findsOneWidget);
    expect(find.byType(ResumeHeroCard), findsNothing);
    expect(find.byType(ThisWeekCard), findsNothing);
    expect(find.text('10 pages this week'), findsOneWidget);
    expect(find.text('MEANWHILE, ON PAGE 27…'), findsOneWidget);
    expect(find.text('PAGE 27 OF 52 · 13 MIN LEFT'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('phone keeps the full hero and the This week card', (t) async {
    await _pump(t, const Size(600, 1000));
    expect(find.byType(ResumeHeroCard), findsOneWidget);
    expect(find.byType(ResumePanelCard), findsNothing);
    expect(find.byType(ThisWeekCard), findsOneWidget);
    expect(find.text('10 pages this week'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('pagesThisWeek sums the last 7 days', () {
    expect(ThisWeekCard.pagesThisWeek(_stats.pagesPerDay), 10);
    expect(ThisWeekCard.pagesThisWeek(const []), 0);
  });
}
