import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../providers/rating_provider.dart';

/// Ratings overview from mirror data only; hidden until something is rated.
class StatsRatingsCard extends ConsumerWidget {
  final Color accent;
  const StatsRatingsCard({super.key, this.accent = AppTheme.accent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ratingSummaryProvider);
    if (s == null || s.count == 0) return const SizedBox.shrink();
    final maxY = s.distribution.reduce((a, b) => a > b ? a : b).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.scheme.s2,
          borderRadius: BorderRadius.circular(AppTheme.r12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RATINGS', style: context.monoCaption),
            const SizedBox(height: 6),
            Text('★ ${s.average.toStringAsFixed(1)}',
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: accent,
                    height: 1.1)),
            Text('${s.count} rated',
                style: TextStyle(color: context.scheme.t3, fontSize: 12)),
            const SizedBox(height: 12),
            SizedBox(
              height: 110,
              child: BarChart(BarChartData(
                maxY: maxY,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(enabled: false),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(),
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (v, _) => Text('${v.toInt() + 1}★',
                          style: TextStyle(
                              color: context.scheme.t3, fontSize: 11)),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < 5; i++)
                    BarChartGroupData(x: i, barRods: [
                      BarChartRodData(
                          toY: s.distribution[i].toDouble(),
                          color: accent,
                          width: 22,
                          borderRadius: BorderRadius.circular(4)),
                    ]),
                ],
              )),
            ),
            if (s.topSeries.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('TOP SERIES', style: context.monoCaption),
              const SizedBox(height: 6),
              for (final t in s.topSeries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(
                        child: Text(t.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text('★ ${t.avg.toStringAsFixed(1)} · ${t.n}',
                        style:
                            TextStyle(color: context.scheme.t2, fontSize: 13)),
                  ]),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
