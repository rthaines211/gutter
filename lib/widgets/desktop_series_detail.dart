import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../config/scheme.dart';
import '../config/shop_colors.dart';
import '../models/series.dart';
import '../providers/library_provider.dart';
import '../providers/mac_library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/mirror_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/review_provider.dart';
import '../providers/source_provider.dart';
import '../screens/reader_screen.dart';
import 'cover_flight_route.dart';
import 'issues_table.dart';
import 'shop_parts.dart';

/// Opens [issue] in the reader with the rest of [detail] as its run.
void openSeriesIssue(BuildContext context, SeriesDetail detail, SeriesIssue issue) {
  final i = detail.issues.indexOf(issue);
  Navigator.of(context).push(readerRoute<void>(
    context,
    comicId: issue.id,
    builder: (_) => ReaderScreen(
      comicId: issue.id,
      comicPath: issue.name,
      initialPage: issue.currentPage ?? 0,
      seriesIssues: detail.issues,
      currentIssueIndex: i >= 0 ? i : 0,
      seriesId: detail.id,
      seriesName: detail.name,
    ),
  ));
}

/// The issue Read opens: in progress first, else the first unread, else
/// (all read) the first.
SeriesIssue? resumeIssueOf(SeriesDetail d) =>
    d.issues.where((i) => i.status == 'in_progress').firstOrNull ??
    d.issues.where((i) => i.status == 'unread').firstOrNull ??
    d.issues.firstOrNull;

/// "DC, 2016–2020": publisher, first year (start year, else year) and the
/// latest issue cover year; missing parts are left out.
String seriesMetaLine(SeriesDetail d) {
  final first = d.startYear ?? d.year;
  final years = [
    for (final i in d.issues) int.tryParse((i.coverDate ?? '').split('-').first),
  ].whereType<int>();
  final last = years.isEmpty ? null : years.reduce((a, b) => a > b ? a : b);
  final span = first == null
      ? last?.toString()
      : last == null || last <= first
          ? '$first'
          : '$first–$last';
  return [d.publisher, span].whereType<String>().where((s) => s.isNotEmpty).join(', ');
}

/// The desktop Series page: it fills the content pane, with the series on the
/// left and its issues, as covers on shelves or as files, on the right. The
/// Series link or Esc returns to the shelves.
class DesktopSeriesDetail extends ConsumerWidget {
  final String seriesId;
  final VoidCallback onBack;
  const DesktopSeriesDetail({super.key, required this.seriesId, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final files = ref.watch(seriesFilesProvider);
    final body = ref.watch(seriesDetailProvider(seriesId)).when(
          loading: () => const SizedBox.shrink(),
          error: (e, _) => Center(
              child: Text('Failed to load: $e', style: TextStyle(color: c.t2))),
          data: (d) => _Page(detail: d, files: files),
        );
    // Back sits outside the data state so loading and errors can leave too.
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onBack},
      child: _TakeFocus(
        child: ColoredBox(
          color: c.bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 24, 12),
                child: Row(children: [
                  Tooltip(
                    message: 'Back to Series',
                    child: TextButton.icon(
                      onPressed: onBack,
                      style: TextButton.styleFrom(
                        foregroundColor: c.tx,
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: Theme.of(context)
                            .textTheme
                            .labelLarge!
                            .copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0),
                      ),
                      icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 13),
                      label: const Text('Series'),
                    ),
                  ),
                  const Spacer(),
                  _ViewSwitch(files: files),
                ]),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

/// Takes focus when the page opens, so Esc goes back. `autofocus` isn't
/// enough: it backs off when the scope remembers another node (the sidebar
/// row or the cover Return opened).
class _TakeFocus extends StatefulWidget {
  final Widget child;
  const _TakeFocus({required this.child});

  @override
  State<_TakeFocus> createState() => _TakeFocusState();
}

class _TakeFocusState extends State<_TakeFocus> {
  final _node = FocusNode(debugLabel: 'series page');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: _node, child: widget.child);
}

/// Covers or files.
class _ViewSwitch extends ConsumerWidget {
  final bool files;
  const _ViewSwitch({required this.files});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    Widget side(IconData icon, String label, bool value) => Tooltip(
          message: label,
          child: Semantics(
            button: true,
            selected: files == value,
            label: label,
            excludeSemantics: true,
            onTap: () => ref.read(seriesFilesProvider.notifier).show(value),
            child: Material(
              color: files == value ? c.button : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: files == value
                    ? BorderSide(color: c.buttonBorder)
                    : BorderSide.none,
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                focusColor: c.accent.withValues(alpha: 0.25),
                onTap: () => ref.read(seriesFilesProvider.notifier).show(value),
                child: SizedBox(
                    width: 34,
                    height: 24,
                    child: Icon(icon,
                        size: 15, color: files == value ? c.tx : c.t2)),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
          color: c.well, borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        side(Icons.grid_view_rounded, 'Covers', false),
        side(Icons.view_list_rounded, 'Files', true),
      ]),
    );
  }
}

class _Page extends ConsumerWidget {
  final SeriesDetail detail;
  final bool files;
  const _Page({required this.detail, required this.files});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = detail;
    final unmatched =
        !ref.watch(hiddenDestinationsProvider).contains(NavDestination.review) &&
            (ref
                    .watch(reviewQueueProvider)
                    .value
                    ?.items
                    .any((i) => i.seriesId == d.id) ??
                false);
    return Column(children: [
      if (unmatched)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
          child: ShopCard(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(children: [
              Icon(Icons.help_outline_rounded,
                  size: 16, color: context.scheme.t2),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Not matched yet.',
                    style: TextStyle(fontSize: 13, color: context.scheme.tx)),
              ),
              ShopButton('Review',
                  onPressed: () => ref
                      .read(navigationProvider.notifier)
                      .go(NavDestination.review)),
            ]),
          ),
        ),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 184 + 24 + 22, child: _About(detail: d)),
          const SizedBox(width: 22),
          Expanded(
            child: files ? _Files(detail: d) : _IssueShelves(detail: d),
          ),
        ]),
      ),
    ]);
  }
}

/// The series itself: cover, name, credits, progress, Read.
class _About extends ConsumerWidget {
  final SeriesDetail detail;
  const _About({required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = detail;
    final c = ShopColors.watch(ref, context);
    final source = ref.watch(activeSourceProvider);
    final covers = ref.watch(coversDirProvider);
    final creators = {d.writer, d.penciller}
        .whereType<String>()
        .where((c) => c.isNotEmpty)
        .join(', ');
    final meta = seriesMetaLine(d);
    final resume = resumeIssueOf(d);
    final number = resume?.number ?? '';
    final quiet = TextStyle(fontSize: 13, height: 1.35, color: c.t2);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 4, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ShelfCover(
            width: 184,
            file: covers == null
                ? null
                : FileImage(File(p.join(covers, '${d.id}.jpg'))),
            url: d.coverUrl.isEmpty ? '' : '${source.baseUrl}${d.coverUrl}',
          ),
          const SizedBox(height: 16),
          ShopHeading(d.name, size: 21),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(meta, style: quiet),
          ],
          if (creators.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(creators, style: quiet),
          ],
          const SizedBox(height: 14),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: d.issueCount > 0 ? d.readCount / d.issueCount : 0,
              minHeight: 4,
              color: c.accent,
              backgroundColor: c.well,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          Text('${d.readCount} of ${d.issueCount} read', style: quiet),
          const SizedBox(height: 14),
          ShopButton(
            number.isEmpty ? 'Read' : 'Read #$number',
            primary: true,
            height: 30,
            onPressed:
                resume == null ? null : () => openSeriesIssue(context, d, resume),
          ),
          if (d.folderPath.isNotEmpty &&
              source.baseUrl.startsWith('http://127.0.0.1:')) ...[
            const SizedBox(height: 8),
            ShopButton(
              'Show in Finder',
              height: 30,
              onPressed: () =>
                  ref.read(macServerClientProvider).revealInFinder(d.folderPath),
            ),
          ],
        ],
      ),
    );
  }
}

/// The issues standing on shelves, in the order the server lists them.
class _IssueShelves extends ConsumerWidget {
  final SeriesDetail detail;
  const _IssueShelves({required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
        builder: (context, box) {
          const gap = 20.0;
          final fit =
              shelfFit(box.maxWidth - 24 - 2 * shelfInset, target: 98, gap: gap);
          final issues = detail.issues;
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(0, 4, 24, 28),
            itemCount: (issues.length / fit.count).ceil(),
            itemBuilder: (_, row) => Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Shelf(cover: fit.cover, gap: gap, items: [
                for (final i in issues.skip(row * fit.count).take(fit.count))
                  _IssueOnShelf(
                      key: ValueKey('issue-${i.id}'),
                      detail: detail,
                      issue: i,
                      width: fit.cover),
              ]),
            ),
          );
        },
      );
}

class _IssueOnShelf extends ConsumerWidget {
  final SeriesDetail detail;
  final SeriesIssue issue;
  final double width;
  const _IssueOnShelf(
      {super.key,
      required this.detail,
      required this.issue,
      required this.width});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(issueCoverUrlProvider(issue.id));
    final status = issueStatusLabel(issue);
    final title = issue.enrichedDisplayTitle ?? issue.displayName;
    return ShelfItem(
      width: width,
      title: title,
      line: status,
      semanticLabel: '$title, $status',
      onOpen: () => openSeriesIssue(context, detail, issue),
      onMenu: (at) => showIssuesMenu(context, ref, at, [issue],
          clicked: issue,
          seriesId: detail.id,
          folderPath: detail.folderPath),
      cover: CoverAnchor(
        comicId: issue.id,
        imageUrl: cover,
        radius: 2,
        child: ShelfCover(width: width, url: cover),
      ),
    );
  }
}

/// Where the series lives on disk, and each issue's file.
class _Files extends ConsumerWidget {
  final SeriesDetail detail;
  const _Files({required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final path = detail.folderPath;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.folder_outlined, size: 17, color: c.t2),
            const SizedBox(width: 8),
            Expanded(
              child: path.isEmpty
                  ? Text("This source doesn't share file locations.",
                      style: TextStyle(fontSize: 13, color: c.t2))
                  : SelectableText(path,
                      style: TextStyle(fontSize: 13, color: c.tx)),
            ),
            if (path.isNotEmpty) ...[
              const SizedBox(width: 8),
              ShopButton('Copy',
                  onPressed: () => Clipboard.setData(ClipboardData(text: path))),
            ],
          ]),
          const SizedBox(height: 8),
          Expanded(
            child: IssuesTable(
              seriesId: detail.id,
              issues: detail.issues,
              folderPath: path,
              onOpen: (i) => openSeriesIssue(context, detail, i),
            ),
          ),
        ],
      ),
    );
  }
}
