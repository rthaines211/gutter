import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/services/review_prompt.dart';
import 'package:comic_reader_app/widgets/pro_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late int asked;
  var n = 0;
  Future<void> finish() => ReviewPrompt.recordFinish('s/${n++}');
  Future<void> request() async => asked++;
  Future<bool> askOn(String version) =>
      ReviewPrompt.maybeAsk(request: request, version: version);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    asked = 0;
    isStore = true;
  });
  tearDown(() => isStore = false);

  test('asks once, only after the 3rd finished issue', () async {
    expect(ReviewPrompt.threshold, 3);
    for (var i = 0; i < ReviewPrompt.threshold - 1; i++) {
      await finish();
    }
    await ReviewPrompt.maybeAsk(request: request, version: '1.0.8');
    expect(asked, 0);

    await finish();
    await ReviewPrompt.maybeAsk(request: request, version: '1.0.8');
    expect(asked, 1);

    await finish();
    await ReviewPrompt.maybeAsk(request: request, version: '1.0.8');
    expect(asked, 1);
  });

  test('never asks in the personal build', () async {
    isStore = false;
    for (var i = 0; i < ReviewPrompt.threshold; i++) {
      await finish();
    }
    await ReviewPrompt.maybeAsk(request: request, version: '1.0.8');
    expect(asked, 0);
  });

  test('maybeAsk says whether it asked', () async {
    for (var i = 0; i < ReviewPrompt.threshold; i++) {
      await finish();
    }
    expect(await ReviewPrompt.maybeAsk(request: request, version: '1.0.8'), isTrue);
    expect(await ReviewPrompt.maybeAsk(request: request, version: '1.0.8'), isFalse);
  });

  group('Pro offer after a finished issue', () {
    test('once, from the 3rd finish, without Pro', () async {
      final p = await SharedPreferences.getInstance();
      for (var i = 0; i < ReviewPrompt.threshold - 1; i++) {
        await finish();
      }
      expect(takeFinishOffer(p, pro: false), isFalse);
      await finish();
      expect(takeFinishOffer(p, pro: false), isTrue);
      expect(takeFinishOffer(p, pro: false), isFalse);
    });

    test('never with Pro or in the personal build', () async {
      final p = await SharedPreferences.getInstance();
      for (var i = 0; i < ReviewPrompt.threshold; i++) {
        await finish();
      }
      expect(takeFinishOffer(p, pro: true), isFalse);
      isStore = false;
      expect(takeFinishOffer(p, pro: false), isFalse);
    });
  });

  test('a re-read issue counts once', () async {
    final p = await SharedPreferences.getInstance();
    for (var i = 0; i < 5; i++) {
      await ReviewPrompt.recordFinish('s/same');
    }
    expect(ReviewPrompt.finishedCount(p), 1);
    await ReviewPrompt.recordFinish('other/same'); // same id, other source
    expect(ReviewPrompt.finishedCount(p), 2);
  });

  test('keeps a count from an older version', () async {
    SharedPreferences.setMockInitialValues({'review_finished_count': 2});
    final p = await SharedPreferences.getInstance();
    await ReviewPrompt.recordFinish('s/new');
    expect(ReviewPrompt.finishedCount(p), 3);
    expect(await ReviewPrompt.maybeAsk(request: request, version: '1.0.8'), isTrue);
  });

  group('per version', () {
    test('asks once per version, after 3 more finished issues', () async {
      for (var i = 0; i < ReviewPrompt.threshold; i++) {
        await finish();
      }
      expect(await askOn('1.0.8'), isTrue);
      for (var i = 0; i < 5; i++) {
        await finish();
      }
      expect(await askOn('1.0.8'), isFalse, reason: 'same version');
      expect(await askOn('1.0.9'), isTrue);
      expect(await askOn('1.1.0'), isFalse, reason: 'no new finishes since');
    });

    test('a new version waits for 3 more finishes', () async {
      for (var i = 0; i < ReviewPrompt.threshold; i++) {
        await finish();
      }
      expect(await askOn('1.0.8'), isTrue);
      for (var i = 0; i < ReviewPrompt.threshold - 1; i++) {
        await finish();
        expect(await askOn('1.0.9'), isFalse);
      }
      await finish();
      expect(await askOn('1.0.9'), isTrue);
      expect(asked, 2);
    });

    test('an ask from 1.0.7 or earlier counts from the update', () async {
      SharedPreferences.setMockInitialValues(
          {'review_finished_count': 7, 'review_prompt_asked': true});
      expect(await askOn('1.0.8'), isFalse);
      for (var i = 0; i < ReviewPrompt.threshold - 1; i++) {
        await finish();
        expect(await askOn('1.0.8'), isFalse);
      }
      await finish();
      expect(await askOn('1.0.8'), isTrue);
      expect(asked, 1);
    });

    test('works without a version from the platform', () async {
      for (var i = 0; i < ReviewPrompt.threshold; i++) {
        await finish();
      }
      expect(await ReviewPrompt.maybeAsk(request: request), isTrue);
      await finish();
      await finish();
      await finish();
      expect(await ReviewPrompt.maybeAsk(request: request), isFalse);
    });
  });
}
