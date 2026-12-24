import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../config/shop_colors.dart';
import '../models/series.dart';
import '../providers/collection_provider.dart';
import '../providers/library_provider.dart';
import '../providers/mac_library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/mirror_provider.dart';
import '../providers/queue_provider.dart';
import '../providers/smart_filter_provider.dart';
import '../providers/source_provider.dart';
import 'facet_picker_sheet.dart';
import 'series_action_sheet.dart' show setSeriesReadState;
import 'shop_parts.dart';
import 'sort_picker_sheet.dart';
import 'sync_progress_view.dart';

/// The Mac's Series header: which view this is, how to sort and filter it, and
/// search. The views themselves are in the sidebar.
class SeriesToolbar extends ConsumerWidget {
  final TextEditingController search;

  /// How many series are listed; null while they load.
  final int? count;
  const SeriesToolbar({super.key, required this.search, required this.count});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final filter = ref.watch(libraryFilterProvider);
    final filters = ref.read(libraryFilterProvider.notifier);
    final active = filter.activeFilterCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 14),
      child: Row(children: [
        // One Expanded: a Flexible beside it would push the buttons mid-row.
        Expanded(
          child: Row(children: [
            Flexible(child: ShopHeading(_title(ref), size: 22)),
            const SizedBox(width: 10),
            if (count case final n?)
              Text('$n', style: TextStyle(fontSize: 13, color: c.t2)),
            const SizedBox(width: 10),
            const SyncIndicator(),
          ]),
        ),
        ShopButton(
          active == 0 ? 'Filter…' : 'Filter ($active)…',
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => const FacetPickerSheet(),
          ),
        ),
        const SizedBox(width: 10),
        ShopPopup<String>(
          semanticLabel: 'Sort by',
          label: SortPickerSheet.options
                  .where((o) => o.key == filter.sort)
                  .firstOrNull
                  ?.label ??
              'Name',
          checked: {filter.sort, filter.order},
          items: [
            for (final o in SortPickerSheet.options) ShopMenuItem(o.key, o.label),
            const ShopMenuItem('asc', 'Ascending', divided: true),
            const ShopMenuItem('desc', 'Descending'),
          ],
          onSelected: (v) {
            if (v == 'asc' || v == 'desc') return filters.setOrder(v);
            filters.setSort(v);
            filters.setOrder(SortPickerSheet.defaultOrderFor(v));
          },
        ),
        const SizedBox(width: 10),
        SizedBox(width: 190, child: _Search(controller: search)),
      ]),
    );
  }

  /// The name of the view the sidebar has selected.
  String _title(WidgetRef ref) {
    final smart = ref.watch(librarySmartFilterProvider);
    if (smart.startsWith('smart:')) {
      return ref
              .watch(smartFilterListProvider)
              .value
              ?.where((f) => smart == 'smart:${f.id}')
              .firstOrNull
              ?.name ??
          'Smart List';
    }
    final collection = ref.watch(activeCollectionProvider);
    if (collection != null) {
      return ref
              .watch(collectionsProvider)
              .value
              ?.where((c) => c.id == collection)
              .firstOrNull
              ?.name ??
          'Collection';
    }
    return switch (ref.watch(libraryFilterProvider.select((f) => f.status))) {
      'in_progress' => 'In Progress',
      'unread' => 'Unread',
      _ => 'Series',
    };
  }
}

class _Search extends ConsumerStatefulWidget {
  final TextEditingController controller;
  const _Search({required this.controller});

  @override
  ConsumerState<_Search> createState() => _SearchState();
}

class _SearchState extends ConsumerState<_Search> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_typed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_typed);
    super.dispose();
  }

  void _typed() => setState(() {}); // the clear button comes and goes

  void _clear() {
    widget.controller.clear();
    ref.read(libraryFilterProvider.notifier).setQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final c = ShopColors.watch(ref, context);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: color, width: width),
        );
    return SizedBox(
      height: 28,
      child: CallbackShortcuts(
        bindings: {
          if (widget.controller.text.isNotEmpty)
            const SingleActivator(LogicalKeyboardKey.escape): _clear,
        },
        child: TextField(
          controller: widget.controller,
          focusNode: ref.watch(librarySearchFocusProvider),
          style: TextStyle(fontSize: 13, color: c.tx),
          textAlignVertical: TextAlignVertical.center,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: c.field,
            hintText: 'Search',
            hintStyle: TextStyle(fontSize: 13, color: c.t2),
            contentPadding: const EdgeInsets.symmetric(vertical: 6),
            prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.t2),
            prefixIconConstraints: const BoxConstraints(minWidth: 30),
            suffixIcon: widget.controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    padding: EdgeInsets.zero,
                    icon: Icon(Icons.cancel_rounded, size: 15, color: c.t2),
                    onPressed: _clear,
                  ),
            suffixIconConstraints:
                const BoxConstraints(minWidth: 28, maxHeight: 28),
            enabledBorder: border(c.buttonBorder),
            focusedBorder: border(c.accent, 2),
          ),
          onChanged: ref.read(libraryFilterProvider.notifier).setQuery,
        ),
      ),
    );
  }
}

/// "15 issues", "5 of 14 read" or "Read": a series' shelf label.
String seriesShelfLine(Series s) => s.isCompleted
    ? 'Read'
    : s.isInProgress
        ? '${s.readCount} of ${s.issueCount} read'
        : s.issueCount == 1
            ? '1 issue'
            : '${s.issueCount} issues';

/// A sliver of [series] on wooden shelves.
class SeriesShelves extends StatelessWidget {
  final List<Series> series;

  /// The focus node for a series' cover.
  final FocusNode Function(String seriesId)? focusNodeFor;
  const SeriesShelves({super.key, required this.series, this.focusNodeFor});

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
        sliver: SliverLayoutBuilder(builder: (context, box) {
          final fit = shelfFit(box.crossAxisExtent - 2 * shelfInset);
          return SliverList.builder(
            itemCount: (series.length / fit.count).ceil(),
            itemBuilder: (_, row) => Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Shelf(cover: fit.cover, items: [
                for (final s
                    in series.skip(row * fit.count).take(fit.count))
                  SeriesOnShelf(
                      key: ValueKey('series-${s.id}'),
                      series: s,
                      focusNode: focusNodeFor?.call(s.id),
                      width: fit.cover),
              ]),
            ),
          );
        }),
      );
}

/// One series standing on a shelf. [labelled] hangs its name on the edge.
class SeriesOnShelf extends ConsumerWidget {
  final Series series;
  final double width;
  final bool labelled;
  final FocusNode? focusNode;
  const SeriesOnShelf({
    super.key,
    required this.series,
    required this.width,
    this.focusNode,
    this.labelled = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final covers = ref.watch(coversDirProvider);
    final server = ref.watch(activeSourceProvider.select((s) => s.baseUrl));
    final line = seriesShelfLine(series);
    return ShelfItem(
      focusNode: focusNode,
      width: width,
      title: labelled ? series.name : null,
      line: line,
      semanticLabel: labelled ? '${series.name}, $line' : series.name,
      onOpen: () {
        HapticFeedback.selectionClick();
        // From the Server page too, where Series isn't showing yet.
        if (!labelled) showSeries(ref);
        ref.read(desktopSeriesProvider.notifier).open(series.id);
      },
      onMenu: (at) => _menu(context, ref, at),
      cover: ShelfCover(
        width: width,
        file: covers == null
            ? null
            : FileImage(File(p.join(covers, '${series.id}.jpg'))),
        url: series.coverUrl.isEmpty ? '' : '$server${series.coverUrl}',
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, Offset at) async {
    final collections = ref.read(collectionsProvider).value ?? const [];
    final queues = ref.read(queuesProvider).value ?? const [];
    final local =
        ref.read(activeSourceProvider).baseUrl.startsWith('http://127.0.0.1:');
    // Not `ref`: the shelf can scroll this item away under the open menu.
    final container = ProviderScope.containerOf(context, listen: false);
    final db = ref.read(mirrorDbProvider);

    Future<void> mark(bool read) async {
      final detail = await db.watchSeriesDetail(series.id).first;
      if (detail != null) {
        await setSeriesReadState(container.read, detail, read: read);
      }
    }

    /// "Add to X", or "Remove from X" when the series is [inIt].
    ShopMenuItem<Future<void> Function()> membership(String name, bool inIt,
            {required Future<void> Function() add,
            required Future<void> Function() remove,
            required bool divided}) =>
        ShopMenuItem(inIt ? remove : add, inIt ? 'Remove from $name' : 'Add to $name',
            divided: divided);

    final inCollections = container.read(collectionsProvider.notifier);
    final inQueues = container.read(queueActionsProvider);
    final choice = await showShopMenu<Future<void> Function()>(context, at, [
      if (!series.isCompleted) ShopMenuItem(() => mark(true), 'Mark as Read'),
      if (!series.isUnread) ShopMenuItem(() => mark(false), 'Mark as Unread'),
      for (final (i, c) in collections.indexed)
        membership(c.name, c.seriesIds.contains(series.id),
            add: () => inCollections.addSeries(c.id, series.id),
            remove: () => inCollections.removeSeries(c.id, series.id),
            divided: i == 0),
      for (final (i, q) in queues.indexed)
        membership(q.name, q.seriesIds.contains(series.id),
            add: () => inQueues.addSeries(q, series.id),
            remove: () => inQueues.removeSeries(q, series.id),
            divided: i == 0),
      if (local && series.folderPath.isNotEmpty)
        ShopMenuItem(
            () => container
                .read(macServerClientProvider)
                .revealInFinder(series.folderPath),
            'Show in Finder',
            divided: true),
    ]);
    await choice?.call();
  }
}
