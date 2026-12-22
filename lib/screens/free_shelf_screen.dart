import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/layout_breakpoint.dart';
import '../config/scheme.dart';
import '../models/free_shelf.dart';
import '../providers/accent_provider.dart';
import '../providers/free_shelf_provider.dart';
import '../providers/local_import_provider.dart';
import '../providers/providers.dart';
import '../providers/source_provider.dart';
import '../services/local_import.dart' show LocalImportError;
import '../widgets/local_import_button.dart';
import '../widgets/spinrack_mark.dart';
import '../widgets/shimmer_box.dart';
import 'onboarding_screen.dart';

/// "Free classics": public-domain comics from the [freeShelfProvider] feed.
/// A tap shows the book with its scan credit, and Download puts it in the
/// "On this device" library (one step, like the sample comic), then opens
/// the Library.
///
/// [welcome] is the first launch with no server (`app.dart`): the shelf
/// opens the app, with server setup and Files import as buttons above it.
/// Without it, a pushed screen (More, the empty local Library).
class FreeShelfScreen extends ConsumerWidget {
  final bool welcome;
  const FreeShelfScreen({super.key, this.welcome = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(freeShelfProvider);
    final title = feed.value?.title ?? 'Free classics';
    final blurb = feed.value?.blurb;
    return Scaffold(
      backgroundColor: context.scheme.bg,
      appBar: welcome
          ? null
          : AppBar(backgroundColor: context.scheme.bg, title: Text(title)),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () {
            HapticFeedback.mediumImpact();
            return refreshFreeShelf(ref);
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (welcome)
                SliverToBoxAdapter(child: _WelcomeHeader(title: title, blurb: blurb))
              else if (blurb != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(blurb, style: TextStyle(color: context.scheme.t2)),
                  ),
                ),
              ...feed.when<List<Widget>>(
                loading: () => [
                  for (var i = 0; i < 2; i++)
                    const SliverToBoxAdapter(child: _ShelfRowShimmer()),
                ],
                error: (_, _) => [_empty(context)],
                data: (f) => f.sections.isEmpty
                    ? [_empty(context)]
                    : [
                        for (final s in f.sections)
                          SliverToBoxAdapter(child: _ShelfRow(section: s)),
                      ],
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    'Public domain in the US. Scans come from volunteers, '
                    'credited on each book.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: context.scheme.t3),
                  ),
                ),
              ),
              if (welcome)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: SampleComicButton(),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 48)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Text(
            "The free shelf couldn't load. Pull down to try again.",
            textAlign: TextAlign.center,
            style: TextStyle(color: context.scheme.t2),
          ),
        ),
      );
}

/// First launch: the app's name, what the shelf is, and the other ways in.
class _WelcomeHeader extends ConsumerWidget {
  final String title;
  final String? blurb;
  const _WelcomeHeader({required this.title, this.blurb});

  Future<void> _connectServer(BuildContext context, WidgetRef ref) async {
    HapticFeedback.selectionClick();
    final config = ref.read(serverConfigProvider);
    final sources = ref.read(sourceListProvider.notifier);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/onboarding/server'),
      builder: (ctx) => OnboardingScreen(
        // Saved as the first launch always did: `app.dart` then swaps this
        // shelf for the shell underneath, and the form closes onto it.
        onConnected: (found) async {
          await config.setServerUrl(found.baseUrl);
          sources.setDefaultServer(found);
          if (ctx.mounted) Navigator.of(ctx).popUntil((r) => r.isFirst);
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SpinRackMark(size: 40, accent: accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(appName,
                    style: Theme.of(context).textTheme.headlineSmall),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(title, style: AppTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            blurb ??
                'Golden Age comics in the public domain, free to keep.',
            style: TextStyle(color: context.scheme.t2),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap one to read it on this ${LayoutBreakpoint.deviceNoun}.',
            style: TextStyle(color: context.scheme.t2),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _connectServer(context, ref),
                icon: Icon(Icons.dns_outlined, color: accent),
                label: Text('Connect a server', style: TextStyle(color: accent)),
              ),
              const LocalImportButton(intoLocal: true),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

const _coverWidth = 112.0;
const _coverHeight = 168.0;

class _ShelfRow extends StatelessWidget {
  final FreeShelfSection section;
  const _ShelfRow({required this.section});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(section.title, style: context.sectionHeader),
          ),
          SizedBox(
            height: _coverHeight + 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: section.books.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) => _BookTile(book: section.books[i]),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShelfRowShimmer extends StatelessWidget {
  const _ShelfRowShimmer();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 0, 0),
        child: SizedBox(
          height: _coverHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < 6; i++)
                const Padding(
                  padding: EdgeInsets.only(right: 14),
                  child: ShimmerBox(
                      width: _coverWidth, height: _coverHeight, radius: 8),
                ),
            ],
          ),
        ),
      );
}

class FreeBookCover extends StatelessWidget {
  final FreeBook book;
  final double width;
  final double height;
  const FreeBookCover(
      {super.key, required this.book, required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      color: context.scheme.s1,
      padding: const EdgeInsets.all(8),
      child: Text(book.title,
          textAlign: TextAlign.center,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: context.scheme.t3)),
    );
    final cover = book.cover;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.r8),
      child: cover == null
          ? placeholder
          : CachedNetworkImage(
              imageUrl: cover,
              width: width,
              height: height,
              fit: BoxFit.cover,
              placeholder: (_, _) => placeholder,
              errorWidget: (_, _, _) => placeholder,
            ),
    );
  }
}

class _BookTile extends StatelessWidget {
  final FreeBook book;
  const _BookTile({required this.book});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _coverWidth,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.r8),
        onTap: () {
          HapticFeedback.selectionClick();
          showFreeBookSheet(context, book);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FreeBookCover(book: book, width: _coverWidth, height: _coverHeight),
            const SizedBox(height: 6),
            Text(book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            if (book.year != null)
              Text('${book.year}',
                  style: TextStyle(fontSize: 12, color: context.scheme.t3)),
          ],
        ),
      ),
    );
  }
}

Future<void> showFreeBookSheet(BuildContext context, FreeBook book) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.scheme.s2,
      builder: (_) => FreeBookSheet(book: book),
    );

/// One book: cover, what it is, who scanned it, and Download.
class FreeBookSheet extends ConsumerWidget {
  final FreeBook book;
  const FreeBookSheet({super.key, required this.book});

  Future<void> _download(BuildContext context, WidgetRef ref) async {
    HapticFeedback.selectionClick();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final List<ImportOutcome> outcomes;
    try {
      outcomes = await ref.read(localImportProvider.notifier).importFree(book);
    } on FreeShelfDownloadException {
      messenger.showSnackBar(SnackBar(
          content: Text("Couldn't download ${book.title}. "
              'Check your connection and try again.')));
      return;
    }
    if (outcomes.isEmpty) return;
    // Back to the shell, on the Library (from a pushed shelf too).
    if (navigator.mounted) navigator.popUntil((r) => r.isFirst);
    final problem = outcomes.first.problem;
    if (problem == null) {
      messenger.showSnackBar(
          SnackBar(content: Text('${book.title} is in your library')));
    } else if (problem != importProblem(LocalImportError.alreadyImported)) {
      messenger.showSnackBar(SnackBar(
          content: Text("Couldn't add ${book.title}: $problem")));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final busy = ref.watch(localImportProvider) != null;
    final scheme = context.scheme;
    final details = [
      if (book.pages case final pages?) '$pages pages',
      if (book.sizeBytes case final bytes?)
        '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB',
    ].join(' · ');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FreeBookCover(book: book, width: 120, height: 180),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(book.title,
                          style: AppTheme.titleMedium.copyWith(fontSize: 20)),
                      if (book.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(book.subtitle, style: TextStyle(color: scheme.t2)),
                      ],
                      if (book.blurb case final blurb?) ...[
                        const SizedBox(height: 8),
                        Text(blurb, style: TextStyle(color: scheme.t2)),
                      ],
                      if (details.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(details,
                            style: TextStyle(fontSize: 12, color: scheme.t3)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (book.creditLine.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Credits', style: context.sectionHeader),
              const SizedBox(height: 4),
              Text(book.creditLine,
                  style: TextStyle(fontSize: 13, color: scheme.t2)),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: accent),
                onPressed: busy ? null : () => _download(context, ref),
                icon: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download_rounded),
                label: Text(busy ? 'Downloading' : 'Download free'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
