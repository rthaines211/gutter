import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/models/stats_summary.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/stats_provider.dart';
import 'package:comic_reader_app/screens/stats_screen.dart';
import 'package:comic_reader_app/widgets/stats_dashboard.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;

Future<FakeProStore> _pump(WidgetTester t, Future<StatsSummary> summary) async {
  isStore = true;
  addTearDown(() => isStore = false);
  t.view.physicalSize = const Size(600, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = FakeProStore();
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      proStoreProvider.overrideWithValue(store),
      statsSummaryProvider.overrideWith((ref) => summary),
    ],
    child: const MaterialApp(home: StatsScreen()),
  ));
  for (var k = 0; k < 4; k++) {
    await t.pump(const Duration(milliseconds: 50));
  }
  return store;
}

void main() {
  testWidgets('store without Pro: this month open, the rest locked',
      (t) async {
    final store = await _pump(t, Future.value(StatsSummary.fromJson({
      'all_time': {'pages_read': 900},
      'this_week': {'pages_read': 40},
      'this_month': {
        'pages_read': 312,
        'issues_finished': 9,
        'time_read_s': 4 * 3600 + 10 * 60,
      },
    })));
    expect(find.textContaining('SO FAR'), findsOneWidget);
    expect(find.text('312'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    expect(find.text('4h 10m'), findsOneWidget);
    expect(find.text('See your whole year'), findsOneWidget);
    // The dashboard is there, blurred, and takes no taps.
    expect(find.byType(StatsDashboard), findsOneWidget);
    expect(find.text(r'Unlock for $12.99'), findsOneWidget);
    await t.tap(find.text(r'Unlock for $12.99'));
    await t.pump();
    expect(store.buys, 1);
    await t.tap(find.text('More about Pro'));
    await t.pumpAndSettle();
    expect(find.text('Restore Purchases'), findsOneWidget);
  });

  testWidgets('still loading: zeros, and the unlock card shows', (t) async {
    await _pump(t, Completer<StatsSummary>().future);
    expect(find.text('0m'), findsOneWidget);
    expect(find.text('See your whole year'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
