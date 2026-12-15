import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/comic_style.dart';
import '../config/reading_estimate.dart';
import '../config/scheme.dart';
import '../config/source_urls.dart';
import '../config/string_utils.dart';
import '../models/reading_progress.dart';
import '../providers/providers.dart';
import '../providers/source_provider.dart';
import 'cover_flight_route.dart';
import 'resume_hero_card.dart' show heroComicInfoProvider;

const _captionYellow = Color(0xFFFFD23F);
const _captionInk = Color(0xFF111111);
const _border = 2.0;
const _gutter = 8.0;

/// The iPad Read tab's resume card: [ResumeHeroCard]'s comic-page look cut
/// down to one row of panels (cover, yellow caption, accent button), so the
/// shelves under it fit on the first screen. The whole card is the tap
/// target.
class ResumePanelCard extends ConsumerWidget {
  final ReadingProgress progress;
  final VoidCallback onTap;

  /// The row's height: the cover's 2:3 panel sets its width.
  static const double height = 200;

  const ResumePanelCard(
      {super.key, required this.progress, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final comic = ComicTokens.watch(ref, context, AppTheme.accent);
    final scheme = context.scheme;
    final info = ref.watch(heroComicInfoProvider(progress.comicId)).value;

    final path = progress.issueName ?? comicIdToPath(progress.comicId);
    final fileName = stripComicExtension(
      path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? path,
    );
    final series = info?.series?.trim() ?? '';
    final number = info?.number?.trim() ?? '';
    final title =
        series.isNotEmpty && number.isNotEmpty ? '$series #$number' : fileName;

    final page = progress.currentPage;
    final total = math.max(progress.totalPages, 1);
    final left = formatMinutesLeft((total - page - 1).clamp(0, total));
    final lead = page == 0 ? 'OUR STORY BEGINS…' : 'MEANWHILE, ON PAGE ${page + 1}…';
    final facts = [
      'PAGE ${page + 1} OF $total',
      if (left.isNotEmpty) left.toUpperCase(),
    ].join(' · ');

    final ink = scheme.ink;
    final accent = AppTheme.accent;
    final onAccent = Scheme.onAccent(accent);

    Widget panel(Widget child, {required Color fill}) => Container(
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: fill,
            border: Border.all(color: ink, width: _border),
          ),
          child: child,
        );

    final coverUrl = ref.watch(activeSourceProvider).page(progress.comicId, 0);
    final cover = panel(
      CoverAnchor(
        comicId: progress.comicId,
        imageUrl: coverUrl,
        radius: 0,
        child: CachedNetworkImage(
          imageUrl: coverUrl,
          httpHeaders: imageHeadersOf(context, coverUrl),
          memCacheWidth: 600,
          fit: BoxFit.cover,
          placeholder: (_, _) => const SizedBox.expand(),
          errorWidget: (_, _, _) => const SizedBox.expand(),
        ),
      ),
      fill: scheme.dark ? Colors.black : _captionInk,
    );

    final caption = panel(
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(lead,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.displayTextStyle(comic, fontSize: 18)
                    .copyWith(color: _captionInk)),
            const SizedBox(height: 6),
            Flexible(
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.displayTextStyle(comic,
                          fontSize: title.length <= 24 ? 34 : 28)
                      .copyWith(color: _captionInk, height: 1.0)),
            ),
            const SizedBox(height: 8),
            Text(facts,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.monoCaption
                    .copyWith(color: _captionInk, fontSize: 12)),
          ],
        ),
      ),
      fill: _captionYellow,
    );

    final button = panel(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(page == 0 ? 'START READING' : 'TURN THE PAGE',
                style: AppTheme.displayTextStyle(comic, fontSize: 28)
                    .copyWith(color: onAccent, height: 1.0)),
            const SizedBox(height: 6),
            Text('→',
                style: TextStyle(fontSize: 34, height: 1, color: onAccent)),
          ],
        ),
      ),
      fill: accent,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Semantics(
        button: true,
        label:
            '${page == 0 ? 'Start' : 'Resume'} $title, page ${page + 1} of $total',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: height * 2 / 3, child: cover),
                const SizedBox(width: _gutter),
                Expanded(child: caption),
                const SizedBox(width: _gutter),
                SizedBox(width: 190, child: button),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
