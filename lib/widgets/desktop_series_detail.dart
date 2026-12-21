import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../models/series.dart';
import '../providers/accent_provider.dart';
import '../providers/library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/providers.dart';
import '../providers/review_provider.dart';
import '../providers/source_provider.dart';
import '../screens/reader_screen.dart';
import 'cover_flight_route.dart';
import 'issue_list_view.dart' show WritebackBadge;
import 'issues_table.dart';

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

/// The issue Continue opens: in progress first, else the first unread, else
/// (all read) the first.
SeriesIssue? resumeIssueOf(SeriesDetail d) =>
    d.issues.where((i) => i.status == 'in_progress').firstOrNull ??
    d.issues.where((i) => i.status == 'unread').firstOrNull ??
    d.issues.firstOrNull;

/// "Continue #2", "Start #1", "Read again"; one-shots drop the number.
String resumeLabelOf(SeriesDetail d) {
  final issue = resumeIssueOf(d);
  if (issue == null) return 'Start';
  final anyRead = d.issues.any((i) => i.status != 'unread');
  if (d.issues.every((i) => i.status == 'completed')) return 'Read again';
  final verb = anyRead ? 'Continue' : 'Start';
  return d.issues.length == 1 ? verb : '$verb ${issue.displayName}';
}

/// "DC · 2016–2020": publisher, first year (start year, else year) and the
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
  return [d.publisher, span].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
}

enum SeriesDetailTab { issues, files }

/// Where the series lives on disk and each issue's file.
class _FilesTab extends ConsumerWidget {
  final SeriesDetail detail;
  const _FilesTab({required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.scheme;
    final path = detail.folderPath;
    if (path.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text("This source doesn't share file locations.",
            style: TextStyle(fontSize: 13, color: s.t2)),
      );
    }
    final local = ref.watch(
        activeSourceProvider.select((s) => s.baseUrl.startsWith('http://127.0.0.1:')));
    final mac = ref.read(macServerClientProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      children: [
        Row(children: [
          Icon(Icons.folder_outlined, size: 18, color: s.t2),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(path, style: TextStyle(fontSize: 13, color: s.tx)),
          ),
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: path)),
            child: const Text('Copy'),
          ),
          if (local)
            TextButton(
              onPressed: () => mac.revealInFinder(path),
              child: const Text('Show in Finder'),
            ),
        ]),
        const SizedBox(height: 8),
        for (final i in detail.issues)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(Icons.insert_drive_file_outlined, size: 15, color: s.t3),
              const SizedBox(width: 8),
              Flexible(
                child: Text(i.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: s.t2)),
              ),
              if (i.writebackStatus != null)
                Tooltip(
                  message: i.writebackError ?? '',
                  child: WritebackBadge(issue: i),
                ),
            ]),
          ),
      ],
    );
  }
}

/// The desktop Series detail: it fills the content pane (the Issues table
/// needs the width), Back or Esc returns to the grid.
class DesktopSeriesDetail extends ConsumerStatefulWidget {
  final String seriesId;
  final VoidCallback onBack;
  const DesktopSeriesDetail({super.key, required this.seriesId, required this.onBack});

  @override
  ConsumerState<DesktopSeriesDetail> createState() => _DesktopSeriesDetailState();
}

class _DesktopSeriesDetailState extends ConsumerState<DesktopSeriesDetail> {
  var _tab = SeriesDetailTab.issues;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(seriesDetailProvider(widget.seriesId));
    final body = async.when(
      loading: () => const SizedBox.shrink(),
      error: (e, _) => Center(
          child: Text('Failed to load: $e', style: TextStyle(color: context.scheme.t2))),
      data: _content,
    );
    // Back sits outside the data state so loading and errors can leave too.
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onBack},
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 24, 0),
              child: TextButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Back'),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }

  Widget _content(SeriesDetail d) {
    final s = context.scheme;
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final serverUrl = ref.watch(activeSourceProvider.select((s) => s.baseUrl));
    final cover = d.coverUrl.isNotEmpty ? '$serverUrl${d.coverUrl}' : null;
    final unmatched = ref.watch(libraryFeaturesProvider) &&
        (ref.watch(reviewQueueProvider).value?.items.any((i) => i.seriesId == d.id) ?? false);
    final creators = {d.writer, d.penciller}
        .whereType<String>()
        .where((c) => c.isNotEmpty)
        .join(', ');
    final meta = seriesMetaLine(d);
    final resume = resumeIssueOf(d);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.r8),
                child: SizedBox(
                  width: 160,
                  height: 246,
                  child: cover == null
                      ? ColoredBox(color: s.s2)
                      : CachedNetworkImage(
                          imageUrl: cover,
                          httpHeaders: imageHeadersOf(context, cover),
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) => ColoredBox(color: s.s2),
                        ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d.name,
                        style: TextStyle(
                            fontSize: 26, fontWeight: FontWeight.w600, color: s.tx)),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(meta, style: TextStyle(fontSize: 14, color: s.t2)),
                    ],
                    if (creators.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(creators, style: TextStyle(fontSize: 14, color: s.t2)),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 280,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: d.issueCount > 0 ? d.readCount / d.issueCount : 0,
                          minHeight: 4,
                          color: accent,
                          backgroundColor: s.s2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('${d.readCount} of ${d.issueCount} read',
                        style: TextStyle(fontSize: 12, color: s.t3)),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: accent),
                      onPressed: resume == null
                          ? null
                          : () => openSeriesIssue(context, d, resume),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(resumeLabelOf(d)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (unmatched)
          Container(
            margin: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            decoration: BoxDecoration(
              color: s.s1,
              borderRadius: BorderRadius.circular(AppTheme.r12),
              border: Border.all(color: s.borderFaint, width: 0.5),
            ),
            child: Row(children: [
              Icon(Icons.help_outline_rounded, size: 16, color: s.t2),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Not matched yet.',
                    style: TextStyle(fontSize: 13, color: s.tx)),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(navigationProvider.notifier).go(NavDestination.review),
                child: const Text('Review'),
              ),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            for (final t in SeriesDetailTab.values)
              TextButton(
                onPressed: () => setState(() => _tab = t),
                style: TextButton.styleFrom(
                  foregroundColor: _tab == t ? s.tx : s.t3,
                ),
                child: Text(t == SeriesDetailTab.issues ? 'Issues' : 'Files',
                    style: TextStyle(
                        fontWeight: _tab == t ? FontWeight.w600 : FontWeight.w500)),
              ),
          ]),
        ),
        Container(height: 0.5, color: s.hair),
        Expanded(
          child: switch (_tab) {
            SeriesDetailTab.issues => IssuesTable(
                seriesId: d.id,
                issues: d.issues,
                folderPath: d.folderPath,
                onOpen: (i) => openSeriesIssue(context, d, i),
              ),
            SeriesDetailTab.files => _FilesTab(detail: d),
          },
        ),
      ],
    );
  }
}
