import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/widgets/reduce_motion.dart';

void main() {
  testWidgets("iOS's Reduce Motion turns on disableAnimations, live",
      (t) async {
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    late bool disabled;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => ReduceMotion(child: child!),
      home: Builder(builder: (context) {
        disabled = MediaQuery.disableAnimationsOf(context);
        return const SizedBox();
      }),
    ));
    expect(disabled, false);

    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await t.pump();
    expect(disabled, true);

    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await t.pump();
    expect(disabled, false);
  });
}
