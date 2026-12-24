import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../models/series.dart';
import '../providers/accent_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/queue_provider.dart';
import '../providers/source_provider.dart';
import '../services/table_selection.dart';
import 'issue_list_view.dart' show WritebackBadge;
import 'series_action_sheet.dart';
import 'shop_parts.dart';

enum IssueSort { number, title, file, date, pages, status }

typedef IssueMarker = Future<void> Function({
  required WidgetRef ref,
  required SeriesIssue issue,
  required String seriesId,
  required bool read,
});

/// Natural issue-number order: 1 < 1.5 < 2 < 10; non-numeric numbers after
/// numeric ones (by text); missing numbers are handled by the caller.
int compareIssueNumbers(String a, String b) {
  final x = double.tryParse(a), y = double.tryParse(b);
  if (x != null && y != null) return x.compareTo(y);
  if (x != null) return -1;
  if (y != null) return 1;
  return a.toLowerCase().compareTo(b.toLowerCase());
}

/// [issues] sorted by [sort]; issues missing the sorted value go last either way.
List<SeriesIssue> sortIssues(List<SeriesIssue> issues, IssueSort sort, bool ascending) {
  Comparable? key(SeriesIssue i) => switch (sort) {
        IssueSort.number => (i.number?.isNotEmpty ?? false) ? i.number : null,
        IssueSort.title => (i.title ?? i.displayName).toLowerCase(),
        IssueSort.file => i.name.toLowerCase(),
        IssueSort.date => (i.coverDate?.isNotEmpty ?? false) ? i.coverDate : null,
        IssueSort.pages => i.totalPages,
        IssueSort.status => const ['unread', 'in_progress', 'completed'].indexOf(i.status),
      };
  final out = [...issues];
  out.sort((a, b) {
    final ka = key(a), kb = key(b);
    if (ka == null || kb == null) return ka == null ? (kb == null ? 0 : 1) : -1;
    final c = sort == IssueSort.number
        ? compareIssueNumbers(ka as String, kb as String)
        : ka.compareTo(kb);
    return ascending ? c : -c;
  });
  return out;
}

String issueStatusLabel(SeriesIssue i) => switch (i.status) {
      'completed' => 'Read',
      'in_progress' when i.currentPage != null && i.totalPages != null =>
        'Page ${i.currentPage! + 1} of ${i.totalPages}',
      'in_progress' => 'In progress',
      _ => 'Unread',
    };

/// Marks [issues] read or unread, saying so if it fails.
Future<void> markIssues(
    BuildContext context, WidgetRef ref, List<SeriesIssue> issues,
    {required String seriesId,
    required bool read,
    IssueMarker mark = markIssue}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    // Local-first: each writes the mirror, then the server (outbox on failure).
    await Future.wait([
      for (final i in issues)
        mark(ref: ref, issue: i, seriesId: seriesId, read: read),
    ]);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text("Couldn't update: $e")));
  }
}

/// The right-click menu for [issues] of a series, clicked on [clicked].
Future<void> showIssuesMenu(
    BuildContext context, WidgetRef ref, Offset at, List<SeriesIssue> issues,
    {required SeriesIssue clicked,
    required String seriesId,
    required String folderPath,
    IssueMarker mark = markIssue}) async {
  final queues = ref.read(queuesProvider).value ?? const [];
  final local =
      ref.read(activeSourceProvider).baseUrl.startsWith('http://127.0.0.1:');
  final choice = await showShopMenu<String>(context, at, [
    const ShopMenuItem('read', 'Mark as Read'),
    const ShopMenuItem('unread', 'Mark as Unread'),
    // Queues hold series, not issues.
    if (queues.isNotEmpty) const ShopMenuItem('queue', 'Add Series to Queue ▸'),
    if (local && folderPath.isNotEmpty)
      const ShopMenuItem('finder', 'Show in Finder'),
  ]);
  if (!context.mounted) return;
  switch (choice) {
    case 'read' || 'unread':
      await markIssues(context, ref, issues,
          seriesId: seriesId, read: choice == 'read', mark: mark);
    case 'queue':
      final q = await showShopMenu<int>(context, at,
          [for (final (k, q) in queues.indexed) ShopMenuItem(k, q.name)]);
      if (q != null && context.mounted) {
        await ref.read(queueActionsProvider).addSeries(queues[q], seriesId);
      }
    case 'finder':
      await ref
          .read(macServerClientProvider)
          .revealInFinder('$folderPath/${clicked.name}');
  }
}

/// The desktop Issues table: sortable columns, Finder-style multi-select,
/// a right-click menu, double-click or Return to read. The title and the
/// narrower columns drop out as the pane narrows; the file never does.
class IssuesTable extends ConsumerStatefulWidget {
  final String seriesId;
  final List<SeriesIssue> issues;

  /// The series' folder on the server, for Show in Finder.
  final String folderPath;
  final void Function(SeriesIssue)? onOpen;

  @visibleForTesting
  final IssueMarker markIssueOverride;

  const IssuesTable({
    super.key,
    required this.seriesId,
    required this.issues,
    this.folderPath = '',
    this.onOpen,
    this.markIssueOverride = markIssue,
  });

  @override
  ConsumerState<IssuesTable> createState() => _IssuesTableState();
}

class _IssuesTableState extends ConsumerState<IssuesTable> {
  var _sort = IssueSort.number;
  var _ascending = true;
  late List<SeriesIssue> _rows;
  final _sel = TableSelection();
  final _focus = FocusNode(debugLabel: 'issues table');

  @override
  void initState() {
    super.initState();
    _rows = sortIssues(widget.issues, _sort, _ascending);
  }

  @override
  void didUpdateWidget(IssuesTable old) {
    super.didUpdateWidget(old);
    if (!identical(old.issues, widget.issues)) _resort();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<SeriesIssue> get _selected =>
      [for (final i in _sel.selected.toList()..sort()) if (i < _rows.length) _rows[i]];

  /// Re-sorts and reselects the same issues by id.
  void _resort() {
    final ids = _selected.map((i) => i.id).toSet();
    _rows = sortIssues(widget.issues, _sort, _ascending);
    _sel.clear();
    for (var k = 0; k < _rows.length; k++) {
      if (ids.contains(_rows[k].id)) _sel.toggle(k);
    }
  }

  void _sortBy(IssueSort s) => setState(() {
        _ascending = s == _sort ? !_ascending : true;
        _sort = s;
        _resort();
      });

  void _press(int row) {
    _focus.requestFocus();
    final keys = HardwareKeyboard.instance;
    setState(() {
      if (keys.isShiftPressed) {
        _sel.extend(row);
      } else if (keys.isMetaPressed) {
        _sel.toggle(row);
      } else {
        _sel.click(row);
      }
    });
  }

  void _open() {
    final first = _selected.firstOrNull;
    if (first != null) widget.onOpen?.call(first);
  }

  Future<void> _menu(int row, Offset at) async {
    if (!_sel.selected.contains(row)) setState(() => _sel.click(row));
    await showIssuesMenu(context, ref, at, _selected,
        clicked: _rows[row],
        seriesId: widget.seriesId,
        folderPath: widget.folderPath,
        mark: widget.markIssueOverride);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _table(context, box.maxWidth));

  Widget _table(BuildContext context, double width) {
    final s = context.scheme;
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    // Without titles that column would only repeat the number or the file.
    final titles = width >= 720 &&
        widget.issues.any((i) => i.title?.isNotEmpty ?? false);
    final dates = width >= 480, pages = width >= 640;
    TextStyle cell([Color? c]) => TextStyle(fontSize: 13, color: c ?? s.tx);

    Widget header(String label, IssueSort sort, {int flex = 0, double? width}) {
      final active = _sort == sort;
      final child = InkWell(
        onTap: () => _sortBy(sort),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Flexible(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? s.tx : s.t3)),
            ),
            if (active)
              Icon(_ascending ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 12, color: s.t2),
          ]),
        ),
      );
      return flex > 0 ? Expanded(flex: flex, child: child) : SizedBox(width: width, child: child);
    }

    Widget row(int k) {
      final i = _rows[k];
      final selected = _sel.selected.contains(k);
      return Listener(
        onPointerDown: (e) {
          if (e.buttons == kSecondaryMouseButton) {
            _menu(k, e.position);
          } else {
            _press(k);
          }
        },
        child: GestureDetector(
          onDoubleTap: () => widget.onOpen?.call(i),
          child: Container(
            key: ValueKey('issue-row-${i.id}'),
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            color: selected
                ? accent.withValues(alpha: 0.22)
                : k.isOdd
                    ? s.s1
                    : Colors.transparent,
            child: Row(children: [
              SizedBox(width: 48, child: Text(i.number ?? '', style: cell())),
              if (titles)
                Expanded(
                  flex: 2,
                  child: Text(i.title ?? i.displayName,
                      overflow: TextOverflow.ellipsis, style: cell()),
                ),
              Expanded(
                flex: 3,
                child: Row(children: [
                  Flexible(
                    child: Text(i.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: cell(titles ? s.t2 : s.tx)),
                  ),
                  if (i.writebackStatus != null)
                    Tooltip(
                      message: i.writebackError ?? '',
                      child: WritebackBadge(issue: i),
                    ),
                  const SizedBox(width: 12),
                ]),
              ),
              if (dates)
                SizedBox(
                    width: 100,
                    child: Text(i.coverDate ?? '',
                        maxLines: 1, style: cell(s.t2))),
              if (pages)
                SizedBox(
                    width: 70,
                    child: Text('${i.totalPages ?? ''}', style: cell(s.t2))),
              SizedBox(
                  width: 110,
                  child: Text(issueStatusLabel(i),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: cell(s.t2))),
            ]),
          ),
        ),
      );
    }

    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyA, meta: true):
            SelectAllTextIntent(SelectionChangedCause.keyboard),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      child: Actions(
        actions: {
          // The Edit menu's Select All sends this too.
          SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
              onInvoke: (_) => setState(() => _sel.all(_rows.length))),
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _open()),
        },
        child: Focus(
          focusNode: _focus,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                header('#', IssueSort.number, width: 48),
                if (titles) header('Title', IssueSort.title, flex: 2),
                header('File', IssueSort.file, flex: 3),
                if (dates) header('Cover date', IssueSort.date, width: 100),
                if (pages) header('Pages', IssueSort.pages, width: 70),
                header('Status', IssueSort.status, width: 110),
              ]),
            ),
            Container(height: 0.5, color: s.hair),
            Expanded(
              child: ListView.builder(
                itemCount: _rows.length,
                itemBuilder: (_, k) => row(k),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
