import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../providers/navigation_provider.dart';
import '../providers/providers.dart';
import '../providers/review_provider.dart';
import '../providers/stats_provider.dart';
import '../screens/stats_screen.dart';

/// Home's small action cards on the desktop.
class _HomeCard extends StatelessWidget {
  final IconData icon;
  final String text, action;
  final VoidCallback onAction;
  const _HomeCard(
      {required this.icon, required this.text, required this.action, required this.onAction});

  @override
  Widget build(BuildContext context) {
    final s = context.scheme;
    return Container(
      width: 360,
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(
        color: s.s1,
        borderRadius: BorderRadius.circular(AppTheme.r16),
        border: Border.all(color: s.borderFaint, width: 0.5),
      ),
      child: Row(children: [
        Icon(icon, size: 18, color: s.t2),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: s.tx)),
        ),
        TextButton(onPressed: onAction, child: Text('$action ▸')),
      ]),
    );
  }
}

/// "12 series need a look", while the Inbox has anything in it.
class InboxCard extends ConsumerWidget {
  const InboxCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(reviewCountProvider);
    if (n <= 0) return const SizedBox.shrink();
    return _HomeCard(
      icon: Icons.inbox_outlined,
      text: '$n series ${n == 1 ? 'needs' : 'need'} a look',
      action: 'Review',
      onAction: () => ref.read(navigationProvider.notifier).go(NavDestination.review),
    );
  }
}

/// "This week: 9 issues · 3h 10m", once something was finished this week.
class WeekCard extends ConsumerWidget {
  const WeekCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(libraryFeaturesProvider)) return const SizedBox.shrink();
    final week = ref.watch(statsSummaryProvider).value?.thisWeek;
    if (week == null || week.issuesFinished <= 0) return const SizedBox.shrink();
    final n = week.issuesFinished;
    return _HomeCard(
      icon: Icons.bar_chart_rounded,
      text: 'This week: $n ${n == 1 ? 'issue' : 'issues'} · ${week.formattedTime}',
      action: 'Recap',
      onAction: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const StatsScreen())),
    );
  }
}
