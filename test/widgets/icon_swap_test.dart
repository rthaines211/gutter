import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/models/download_item.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/services/download_manager.dart';
import 'package:comic_reader_app/widgets/download_button.dart';
import 'package:comic_reader_app/widgets/icon_swap.dart';

DownloadManagerState _state(DownloadStatus status, [int bytes = 0]) =>
    DownloadManagerState(queue: [
      DownloadItem(
        comicId: 'c',
        sourceId: 's',
        seriesId: 'x',
        seriesName: 'Saga',
        comicName: 'Saga 001',
        totalBytes: 100,
        downloadedBytes: bytes,
        status: status,
        addedAt: DateTime(2026),
      ),
    ]);

void main() {
  Widget swap(IconData icon, {bool reduced = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: IconSwap(child: Icon(icon, key: ValueKey(icon))),
        ),
      );
  final scales = find.descendant(
      of: find.byType(IconSwap), matching: find.byType(ScaleTransition));

  testWidgets('both icons show mid-swap, then only the new one', (t) async {
    await t.pumpWidget(swap(Icons.bookmark_border));
    await t.pumpWidget(swap(Icons.bookmark));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(Icon), findsNWidgets(2));
    expect(scales, findsNWidgets(2));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.bookmark), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border), findsNothing);
  });

  testWidgets('Reduce Motion fades without scaling', (t) async {
    await t.pumpWidget(swap(Icons.bookmark_border, reduced: true));
    await t.pumpWidget(swap(Icons.bookmark, reduced: true));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(Icon), findsNWidgets(2));
    expect(scales, findsNothing);
  });

  testWidgets('download button swaps on a status change only', (t) async {
    final states = StreamController<DownloadManagerState>();
    addTearDown(states.close);
    await t.pumpWidget(ProviderScope(
      overrides: [downloadStateProvider.overrideWith((_) => states.stream)],
      child: MaterialApp(
        home: DownloadButton(comicId: 'c', sourceId: 's', onTap: () {}),
      ),
    ));
    Future<void> emit(DownloadManagerState s) async {
      states.add(s);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    // The first load isn't a change: no swap from the download arrow.
    await emit(_state(DownloadStatus.downloading, 10));
    expect(scales, findsOneWidget);
    // Progress isn't either.
    await emit(_state(DownloadStatus.downloading, 60));
    expect(scales, findsOneWidget);

    await emit(_state(DownloadStatus.completed, 100));
    expect(scales, findsNWidgets(2));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(scales, findsOneWidget);
  });
}
