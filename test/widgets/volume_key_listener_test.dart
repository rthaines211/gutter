import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/widgets/volume_key_listener.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake phone volume: [steps] whole steps, or continuous when 0, that
/// reports every change (its own resets included), as Android and iOS do.
class _Volume {
  _Volume(this.t, this.steps);
  final WidgetTester t;
  final int steps;
  double value = 0.8;

  static const method = MethodChannel('com.yosemiteyss.flutter_volume_controller/method');
  static const event = EventChannel('com.yosemiteyss.flutter_volume_controller/event');
  MockStreamHandlerEventSink? sink;

  void install() {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(method, (call) async {
      switch (call.method) {
        case 'getVolume':
          return '$value';
        case 'setVolume':
          final v = (call.arguments as Map)['volume'] as double;
          move(steps == 0 ? v : (v * steps).truncate() / steps);
      }
      return null;
    });
    m.setMockStreamHandler(event, MockStreamHandler.inline(onListen: (_, s) {
      sink = s;
      s.success('$value'); // emitOnStart
    }));
    addTearDown(() {
      m.setMockMethodCallHandler(method, null);
      m.setMockStreamHandler(event, null);
    });
  }

  void move(double to) {
    if (to == value) return;
    value = to;
    sink?.success('$value');
  }

  void press(int dir) => move(value + dir / (steps == 0 ? 16 : steps));
}

void main() {
  tearDown(() => isAndroid = false);

  for (final (name, android, steps) in [('Android, 15 steps', true, 15), ('Android, 25 steps', true, 25), ('iOS', false, 0)]) {
    testWidgets('$name: one press is one turn, and opening turns nothing',
        (t) async {
      isAndroid = android;
      final volume = _Volume(t, steps)..install();
      final turns = <String>[];
      await t.pumpWidget(VolumeKeyListener(
        onVolumeUp: () => turns.add('up'),
        onVolumeDown: () => turns.add('down'),
        child: const SizedBox(),
      ));
      await t.pump();
      await t.pump();
      expect(turns, isEmpty);

      volume.press(1);
      await t.pump();
      await t.pump();
      expect(turns, ['up']);

      volume.press(-1);
      await t.pump();
      await t.pump();
      expect(turns, ['up', 'down']);
    });
  }
}
