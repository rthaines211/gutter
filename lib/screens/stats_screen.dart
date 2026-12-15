import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../providers/pro_provider.dart';
import '../providers/stats_provider.dart';
import '../widgets/pro_sheet.dart';
import '../widgets/stats_dashboard.dart';
import '../widgets/stats_history_list.dart';
import '../widgets/stats_share_card.dart';
import '../providers/accent_provider.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    if (!ref.watch(proProvider)) return StatsLockedView(accent: accent);
    final summaryAsync = ref.watch(statsSummaryProvider);

    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: accent,
          backgroundColor: context.scheme.s2,
          onRefresh: () async {
            HapticFeedback.mediumImpact();
            ref.invalidate(statsSummaryProvider);
            ref.read(statsHistoryProvider.notifier).refresh();
            await ref.read(statsSummaryProvider.future);
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Stats', style: AppTheme.titleLarge),
                            const SizedBox(height: 2),
                            Text('Your reading activity', style: context.monoLabel),
                          ],
                        ),
                      ),
                      // Hidden until there is something to show (and while loading).
                      if (summaryAsync.value case final summary? when !StatsShareCard.isEmpty(summary))
                        Builder(
                          builder: (context) => IconButton(
                            tooltip: 'Share your stats',
                            icon: Icon(Icons.ios_share, color: accent),
                            onPressed: () => shareStatsCard(context, summary, accent),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: summaryAsync.when(
                  loading: () => SizedBox(
                    height: 200,
                    child: Center(child: CircularProgressIndicator(color: accent)),
                  ),
                  error: (err, _) => Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text('Failed to load stats: $err',
                        style: TextStyle(color: context.scheme.t2)),
                  ),
                  data: (summary) => StatsDashboard(summary: summary, accent: accent),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                  child: Text('Reading History', style: AppTheme.titleMedium),
                ),
              ),
              const StatsHistoryList(),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
      ),
    );
  }
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December',
];

/// Stats without Pro: this month's three totals stay open, the rest of the
/// dashboard shows blurred under an unlock card. The numbers are the
/// reader's own (sessions are recorded with or without Pro).
class StatsLockedView extends ConsumerWidget {
  final Color accent;
  const StatsLockedView({super.key, required this.accent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(statsSummaryProvider).value;
    final month = _months[DateTime.now().month - 1].toUpperCase();
    final m = summary?.thisMonth;
    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 120),
          children: [
            Text('$month SO FAR',
                style: context.monoCaption.copyWith(
                    fontSize: 11, fontWeight: FontWeight.w700, color: accent)),
            const SizedBox(height: 2),
            const Text('Stats', style: AppTheme.titleLarge),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: _Total(value: '${m?.pagesRead ?? 0}', label: 'pages')),
                const SizedBox(width: 8),
                Expanded(child: _Total(value: '${m?.issuesFinished ?? 0}', label: 'issues done')),
                const SizedBox(width: 8),
                Expanded(child: _Total(value: m?.formattedTime ?? '0m', label: 'reading')),
              ],
            ),
            const SizedBox(height: 16),
            Stack(
              children: [
                // Their own charts, blurred and out of reach.
                ExcludeSemantics(
                  child: IgnorePointer(
                    child: SizedBox(
                      height: 420,
                      child: ClipRect(
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                          child: Opacity(
                            opacity: 0.8,
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              maxHeight: double.infinity,
                              child: summary == null
                                  ? const SizedBox(height: 420)
                                  : StatsDashboard(
                                      summary: summary, accent: accent, chartsOnly: true),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  top: 60,
                  child: _UnlockCard(accent: accent),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  final String value;
  final String label;
  const _Total({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.scheme.s1,
        borderRadius: BorderRadius.circular(AppTheme.r14),
        border: Border.all(color: context.scheme.borderFaint),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, height: 1.1)),
          ),
          const SizedBox(height: 2),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.scheme.t2)),
        ],
      ),
    );
  }
}

/// "See your whole year" over the blurred charts. Unlock buys through the
/// same path as the Pro sheet; with no store product it opens the sheet.
class _UnlockCard extends ConsumerStatefulWidget {
  final Color accent;
  const _UnlockCard({required this.accent});

  @override
  ConsumerState<_UnlockCard> createState() => _UnlockCardState();
}

class _UnlockCardState extends ConsumerState<_UnlockCard> {
  late final _product = ref.read(proProvider.notifier).product;

  Future<void> _buy() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(proProvider.notifier).buy();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't start the purchase. Try Restore Purchases.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.scheme.s2,
        borderRadius: BorderRadius.circular(AppTheme.r18),
        border: Border.all(color: context.scheme.borderFaint),
        boxShadow: const [
          BoxShadow(color: Color(0x40000000), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, size: 18, color: context.scheme.tx),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('See your whole year',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Streaks, the hours you read most, your top series and writers, '
            'and a card to share.',
            style: TextStyle(fontSize: 14, height: 1.4, color: context.scheme.t2),
          ),
          const SizedBox(height: 12),
          FutureBuilder(
            future: _product,
            builder: (context, snap) {
              final product = snap.data;
              return FilledButton(
                style: FilledButton.styleFrom(backgroundColor: widget.accent),
                onPressed: product != null ? _buy : () => showProSheet(context),
                child: Text(product != null
                    ? 'Unlock for ${product.price}'
                    : 'See SpinRack Pro'),
              );
            },
          ),
          TextButton(
            onPressed: () => showProSheet(context),
            child: const Text('More about Pro'),
          ),
        ],
      ),
    );
  }
}
