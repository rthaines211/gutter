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
import 'series_action_sheet.dart';

enum IssueSort { number, title, date, pages, status }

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

/// The desktop Issues table: sortable columns, Finder-style multi-select,
/// a right-click menu, double-click or Return to read.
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

  Future<void> _mark(List<SeriesIssue> issues, bool read) async {
    try {
      // Local-first: each writes the mirror, then the server (outbox on failure).
      await Future.wait([
        for (final i in issues)
          widget.markIssueOverride(
              ref: ref, issue: i, seriesId: widget.seriesId, read: read),
      ]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text("Couldn't update: $e")));
      }
    }
  }

  Future<void> _menu(int row, Offset at) async {
    if (!_sel.selected.contains(row)) setState(() => _sel.click(row));
    final targets = _selected;
    final clicked = _rows[row];
    final queues = ref.read(queuesProvider).value ?? const [];
    final local =
        ref.read(activeSourceProvider).baseUrl.startsWith('http://127.0.0.1:');
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final pos = RelativeRect.fromRect(
        at & Size.zero, Offset.zero & overlay.size);
    final choice = await showMenu<String>(context: context, position: pos, items: [
      const PopupMenuItem(value: 'read', child: Text('Mark as Read')),
      const PopupMenuItem(value: 'unread', child: Text('Mark as Unread')),
      if (queues.isNotEmpty)
        // Queues hold series, not issues.
        const PopupMenuItem(value: 'queue', child: Text('Add Series to Queue ▸')),
      if (local && widget.folderPath.isNotEmpty)
        const PopupMenuItem(value: 'finder', child: Text('Show in Finder')),
    ]);
    if (!mounted) return;
    switch (choice) {
      case 'read':
        await _mark(targets, true);
      case 'unread':
        await _mark(targets, false);
      case 'queue':
        final q = await showMenu<int>(context: context, position: pos, items: [
          for (var k = 0; k < queues.length; k++)
            PopupMenuItem(value: k, child: Text(queues[k].name)),
        ]);
        if (q != null && mounted) {
          await ref.read(queueActionsProvider).addSeries(queues[q], widget.seriesId);
        }
      case 'finder':
        await ref
            .read(macServerClientProvider)
            .revealInFinder('${widget.folderPath}/${clicked.name}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.scheme;
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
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
              SizedBox(width: 60, child: Text(i.number ?? '', style: cell())),
              Expanded(
                flex: 1,
                child: Text(i.title ?? i.displayName,
                    overflow: TextOverflow.ellipsis, style: cell()),
              ),
              SizedBox(width: 120, child: Text(i.coverDate ?? '', style: cell(s.t2))),
              SizedBox(width: 70, child: Text('${i.totalPages ?? ''}', style: cell(s.t2))),
              SizedBox(width: 130, child: Text(issueStatusLabel(i), style: cell(s.t2))),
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
                header('#', IssueSort.number, width: 60),
                header('Title', IssueSort.title, flex: 1),
                header('Cover date', IssueSort.date, width: 120),
                header('Pages', IssueSort.pages, width: 70),
                header('Status', IssueSort.status, width: 130),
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
