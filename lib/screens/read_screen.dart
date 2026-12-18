import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_theme.dart';
import '../config/comic_style.dart';
import '../config/layout_breakpoint.dart';
import '../config/scheme.dart';
import '../config/string_utils.dart';
import '../models/arc.dart';
import '../models/reading_progress.dart';
import '../providers/arc_provider.dart';
import '../services/arc_shelves.dart';
import 'arc_common.dart';
import '../providers/connectivity_provider.dart';
import '../providers/download_provider.dart';
import '../providers/mirror_provider.dart';
import '../providers/read_tab_provider.dart';
import '../providers/providers.dart';
import '../providers/source_provider.dart';
import '../providers/scan_status_provider.dart';
import '../widgets/home_cards.dart';
import '../widgets/just_added_card.dart';
import '../widgets/resume_hero_card.dart';
import '../widgets/resume_panel_card.dart';
import '../widgets/scan_banner.dart';
import '../widgets/shimmer_box.dart';
import '../widgets/streak_chip.dart';
import '../widgets/sync_progress_view.dart';
import '../widgets/this_week_card.dart';
import '../widgets/up_next_card.dart';
import 'reader_screen.dart';
import 'series_detail_screen.dart';
import '../widgets/cover_flight_route.dart';

class ReadScreen extends ConsumerWidget {
  const ReadScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dataAsync = ref.watch(readTabProvider);
    final serverUrl = ref.watch(activeSourceProvider.select((s) => s.baseUrl));
    final tablet = LayoutBreakpoint.isTablet(context);

    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: SafeArea(
        bottom: false,
        child: dataAsync.when(
          // A first sync can start before the shelves' first read lands:
          // show its progress card, not bare placeholders that look stuck.
          loading: () => FirstSyncCard.shows(ref.watch(syncProgressProvider))
              ? const Center(child: SizedBox(height: 440, child: FirstSyncCard()))
              : _buildShimmer(tablet),
          error: (err, _) => Center(
            child: Text('Failed to load: $err',
                style: TextStyle(color: context.scheme.t2)),
          ),
          data: (data) => _buildContent(context, ref, data, serverUrl, tablet),
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    ReadTabData data,
    String serverUrl,
    bool tablet,
  ) {
    final comic = ComicTokens.watch(ref, context, AppTheme.accent);
    final desktop = LayoutBreakpoint.isDesktop(context);
    final offline = !ref.watch(connectivityProvider);
    final scan = ref.watch(scanStatusProvider);
    final firstScan =
        ref.watch(isCustomSourceProvider) && FirstScanProgress.shows(scan);
    if (offline) {
      // Offline, the shelves hold only what can open: comics on the device,
      // and series with at least one.
      final on = ref.watch(onDeviceProvider);
      data = ReadTabData(
        continueReading: data.continueReading
            .where((p) => on.comicIds.contains(p.comicId))
            .toList(),
        recentSeries: data.recentSeries
            .where((s) => on.perSeries.containsKey(s.id))
            .toList(),
        stats: data.stats,
      );
    }
    final empty = data.heroProgress == null && data.justAdded.isEmpty;
    final firstSync =
        empty && !firstScan && FirstSyncCard.shows(ref.watch(syncProgressProvider));
    return RefreshIndicator(
      color: AppTheme.accent,
      backgroundColor: context.scheme.s2,
      onRefresh: () async {
        HapticFeedback.mediumImpact();
        final engine = ref.read(syncEngineProvider);
        if (engine != null) {
          try {
            await engine.sync(force: true);
          } catch (_) {}
        }
        return ref.refresh(readTabProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.only(bottom: 120),
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _dateLabel(),
                        style: AppTheme.monoLabel.copyWith(
                          fontSize: 11,
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(desktop ? 'Home' : 'Read',
                              style: AppTheme.displayTextStyle(comic)),
                          // iPad: This week is a chip here, so the shelves
                          // get the first screen. The Mac has its WeekCard.
                          if (tablet && !desktop && data.stats != null) ...[
                            const SizedBox(width: 12),
                            _WeekChip(
                                pages: ThisWeekCard.pagesThisWeek(
                                    data.stats!.pagesPerDay)),
                          ],
                          if (!empty) ...[
                            const SizedBox(width: 10),
                            const Flexible(child: SyncIndicator()),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (data.stats != null)
                  StreakChip(
                    days: data.stats!.streak.current,
                    comic: comic,
                    ),
              ],
            ),
          ),

          if (!empty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SyncIndicator.strip(),
            ),

          // Hero card: on iPad one row of panels, so three shelves fit on
          // the first screen.
          if (data.heroProgress != null)
            tablet
                ? ResumePanelCard(
                    progress: data.heroProgress!,
                    onTap: () => _openReader(context, ref, data.heroProgress!),
                  )
                : ResumeHeroCard(
                    progress: data.heroProgress!,
                    serverUrl: serverUrl,
                    onTap: () => _openReader(context, ref, data.heroProgress!),
                  ),

          // This week activity card (a chip by the title on iPad)
          if (data.stats != null && !tablet)
            ThisWeekCard(
              pagesPerDay: data.stats!.pagesPerDay,
              comic: comic,
              accent: AppTheme.accent,
            ),

          // Up Next shelf
          if (data.upNext.isNotEmpty)
            _buildShelf(
              comic: comic,
              title: 'Up next',
              trailing: '${data.upNext.length} IN QUEUE',
              height: UpNextCard.shelfHeight(context),
              children: data.upNext.map((p) => UpNextCard(
                progress: p,
                serverUrl: serverUrl,
                onTap: () => _openReader(context, ref, p),
              )).toList(),
            ),

          // The user's own reading orders, one row each.
          _ReadingOrderShelves(comic: comic, offline: offline),

          // Just Added shelf
          if (data.justAdded.isNotEmpty)
            _buildShelf(
              comic: comic,
              title: 'Just added',
              height: 220,
              children: data.justAdded.map((s) => JustAddedCard(
                series: s,
                serverUrl: serverUrl,
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(
                    settings: const RouteSettings(name: '/series-detail'),
                    builder: (_) => SeriesDetailScreen(seriesId: s.id),
                  ));
                },
              )).toList(),
            ),

          if (desktop)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [InboxCard(), WeekCard()],
              ),
            ),

          // Empty state: during the server's first scan, its progress (the
          // Library tab, always mounted in the IndexedStack, starts the watch).
          if (empty && firstScan)
            SizedBox(height: 440, child: FirstScanProgress(scan: scan))
          else if (firstSync)
            const SizedBox(height: 440, child: FirstSyncCard())
          else if (empty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
              child: Center(
                child: Text(
                  'No comics in progress.\nStart reading from the Library tab.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: context.scheme.t3, fontSize: 15, height: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Widget _buildShelf({
    required ComicTokens comic,
    required String title,
    required double height,
    required List<Widget> children,
    String? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(title,
                      style: AppTheme.displayTextStyle(comic, fontSize: 22)),
                ),
                if (trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Builder(
                      builder: (context) => Text(trailing,
                          style: context.monoCaption.copyWith(fontSize: 11)),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: height,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: children.length,
              separatorBuilder: (context, index) => const SizedBox(width: 12),
              itemBuilder: (context, i) => children[i],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShimmer(bool tablet) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 120),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              ShimmerBox(width: 120, height: 12),
              SizedBox(height: 8),
              ShimmerBox(width: 100, height: 34),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: ShimmerBox(
              height: tablet ? ResumePanelCard.height : 380,
              radius: AppTheme.r28),
        ),
        if (!tablet)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: ShimmerBox(height: 72, radius: AppTheme.r18),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: ShimmerBox(width: 80, height: 18),
        ),
        SizedBox(
          height: 190,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: 4,
            separatorBuilder: (context, index) => const SizedBox(width: 12),
            itemBuilder: (context, index) => const ShimmerBox(
              width: 150,
              height: 190,
              radius: AppTheme.r18,
            ),
          ),
        ),
      ],
    );
  }

  void _openReader(BuildContext context, WidgetRef ref, ReadingProgress progress) {
    // Gutter ids decode to a path (folder = series); Komga's don't, so its
    // issue name stands in.
    final decoded = comicIdToPath(progress.comicId);
    final path = decoded != progress.comicId
        ? decoded
        : progress.issueName ?? decoded;
    Navigator.push(context, readerRoute(
      context,
      comicId: progress.comicId,
      builder: (_) => ReaderScreen(
        comicId: progress.comicId,
        comicPath: path,
        // A finished book reopens at the start, as arcs do; its saved page
        // is pageCount, one past the last image.
        initialPage: progress.currentPage >= progress.totalPages
            ? 0
            : progress.currentPage,
      ),
    )).then((_) => ref.invalidate(readTabProvider));
  }

  String _dateLabel() {
    const days = [
      'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY',
      'FRIDAY', 'SATURDAY', 'SUNDAY'
    ];
    const months = [
      'JANUARY', 'FEBRUARY', 'MARCH', 'APRIL',
      'MAY', 'JUNE', 'JULY', 'AUGUST',
      'SEPTEMBER', 'OCTOBER', 'NOVEMBER', 'DECEMBER'
    ];
    final now = DateTime.now();
    return '${days[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}';
  }
}

/// One shelf per user-made arc (source 'user'): issue covers in arc order,
/// starting at the next unread. Finished arcs drop off. Tapping opens the
/// reader on the whole arc, so swiping on follows the arc.
class _ReadingOrderShelves extends ConsumerWidget {
  final ComicTokens comic;
  final bool offline;
  const _ReadingOrderShelves({required this.comic, required this.offline});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = (ref.watch(arcsProvider).value ?? const <Arc>[])
        .where((a) => a.source == 'user')
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final arc in mine)
          _ReadingOrderShelf(arc: arc, comic: comic, offline: offline),
      ],
    );
  }
}

class _ReadingOrderShelf extends ConsumerWidget {
  static const _coverW = 120.0;
  final Arc arc;
  final ComicTokens comic;
  final bool offline;
  const _ReadingOrderShelf(
      {required this.arc, required this.comic, required this.offline});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final issues = ref.watch(arcIssuesProvider(arc.id)).value;
    if (issues == null || issues.isEmpty) return const SizedBox.shrink();
    final start = arcCurrentIndex(issues);
    if (start < 0) return const SizedBox.shrink();
    // Offline, like the other shelves: only what can open.
    final onDevice = offline ? ref.watch(onDeviceProvider).comicIds : null;
    final shown = [
      for (var i = start; i < issues.length; i++)
        if (onDevice == null || onDevice.contains(issues[i].id)) i,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    final read = issues.where((i) => i.status == 'completed').length;
    return ReadScreen._buildShelf(
      comic: comic,
      title: arc.name,
      trailing: '$read OF ${issues.length} READ',
      height: _coverW * 1.5 + 40,
      children: [
        for (final i in shown)
          GestureDetector(
            onTap: () => openArcIssue(context, arc, issues, i),
            child: SizedBox(
              width: _coverW,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ArcCover(
                    comicId: issues[i].id,
                    url: ref.watch(issueCoverUrlProvider(issues[i].id)),
                    width: _coverW,
                    height: _coverW * 1.5,
                    radius: AppTheme.r8,
                    placeholderIcon: Icons.menu_book_rounded,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    issueLabel(issues[i]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12, height: 1.2, color: context.scheme.t2),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// iPad Read tab: "10 pages this week" beside the title, in place of the
/// This week card.
class _WeekChip extends StatelessWidget {
  final int pages;
  const _WeekChip({required this.pages});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: context.scheme.s1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: context.scheme.borderFaint, width: 0.5),
      ),
      child: Text(
        '$pages ${pages == 1 ? 'page' : 'pages'} this week',
        style: context.monoCaption.copyWith(fontSize: 11),
      ),
    );
  }
}
