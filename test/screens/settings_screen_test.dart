import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/settings_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

Future<void> _pump(WidgetTester t, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      connectivityProvider.overrideWith(_Online.new),
      apiClientProvider
          .overrideWithValue(ApiClient(baseUrl: 'http://t', deviceId: 'd')),
    ],
    child: MaterialApp(home: home),
  ));
  await t.pump();
}

void main() {
  testWidgets('pushed from More: a Back button pops it', (t) async {
    await _pump(
        t,
        Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.push(c,
                    MaterialPageRoute(builder: (_) => const SettingsScreen())),
                child: const Text('open'))));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Back'), findsOneWidget);
    await t.tap(find.byTooltip('Back'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a rail tab (nothing to pop) has no Back button', (t) async {
    await _pump(t, const SettingsScreen());
    expect(find.byTooltip('Back'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('accent swatches are labelled for VoiceOver', (t) async {
    final handle = t.ensureSemantics();
    await _pump(t, const SettingsScreen());
    expect(find.bySemanticsLabel('comic red accent'), findsOneWidget);
    handle.dispose();
    await t.pumpWidget(const SizedBox());
  });
}
