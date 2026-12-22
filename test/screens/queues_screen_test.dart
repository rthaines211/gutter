
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/queue_provider.dart';
import 'package:comic_reader_app/screens/queue_detail_screen.dart';
import 'package:comic_reader_app/screens/queues_screen.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MirrorDatabase db;
  late QueueActions actions;

  setUp(() {
    db = MirrorDatabase(NativeDatabase.memory());
    addTearDown(() => db.close());
    actions = QueueActions(db: db, outbox: null, syncEngine: null);
  });

  Future<void> settle(WidgetTester t) async {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await t.pump();
  }

  // Not pumpAndSettle: a spinner, if one shows, never settles.
  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(WidgetTester t, Widget home) async {
    await t.pumpWidget(ProviderScope(
      overrides: [
        mirrorDbProvider.overrideWithValue(db),
        queueActionsProvider.overrideWithValue(actions),
      ],
      child: MaterialApp(home: home),
    ));
    await settle(t);
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('swipe a queue and confirm deletes it', (t) async {
    await t.runAsync(() => actions.create('Weekend'));
    await pump(t, const QueuesScreen());
    expect(find.text('Weekend'), findsOneWidget);

    await t.drag(find.text('Weekend'), const Offset(-600, 0));
    await frames(t);
    await t.tap(find.text('Delete'));
    await frames(t);
    await settle(t);

    expect(await t.runAsync(() => db.watchQueues().first), isEmpty);
    expect(find.text('No queues yet'), findsOneWidget);
    await done(t);
  });

  testWidgets('a deleted queue shows a message, not a spinner', (t) async {
    await pump(t, const QueueDetailScreen(queueId: 'gone'));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('This queue was deleted'), findsOneWidget);
    await done(t);
  });
}
