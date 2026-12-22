import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_theme.dart';
import '../config/comic_style.dart';
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../providers/accent_provider.dart';
import '../providers/collection_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/providers.dart';
import '../providers/review_provider.dart';
import '../providers/smart_filter_provider.dart';
import '../services/mac_server.dart';
import 'spinrack_mark.dart';

/// The state dot's colour, in the sidebar and on the Server page: green while
/// serving, amber when something needs fixing, grey when stopped.
Color macServerColor(BuildContext context, MacServerStatus s) {
  final needsFixing = s.problem != null ||
      s.folders.any((f) => !f.online) ||
      (!s.isUp && s.detail.isNotEmpty);
  return needsFixing
      ? AppTheme.amber
      : s.isUp
          ? AppTheme.green
          : context.scheme.t3;
}

/// Whether the desktop sidebar shows. Not persisted.
class SidebarVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void toggle() => state = !state;
}

final sidebarVisibleProvider =
    NotifierProvider<SidebarVisibleNotifier, bool>(SidebarVisibleNotifier.new);

/// The Mac window's 232pt sidebar: the server (with its state), the Inbox,
/// Series, collections and smart lists.
class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({super.key});

  static const _rows = [
    (dest: NavDestination.server, icon: Icons.dns_rounded, label: 'Server'),
    (dest: NavDestination.review, icon: Icons.inbox_rounded, label: 'Inbox'),
    (dest: NavDestination.library, icon: Icons.auto_stories_rounded, label: 'Series'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(navigationProvider);
    final online = ref.watch(connectivityProvider);
    final hidden = {
      ...ref.watch(hiddenDestinationsProvider),
      if (!online) ...onlineOnlyDestinations,
    };
    final features = ref.watch(libraryFeaturesProvider);
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final reviewCount = ref.watch(reviewCountProvider);
    final collections =
        features ? ref.watch(collectionsProvider).value ?? const [] : const [];
    final smartFilters = features
        ? ref.watch(smartFilterListProvider).value ?? const []
        : const [];
    final mac = ref.watch(macServerProvider);

    void go(NavDestination d) {
      HapticFeedback.selectionClick();
      ref.read(navigationProvider.notifier).go(d);
    }

    Widget navRow(({NavDestination dest, IconData icon, String label}) r) =>
        _NavRow(
          icon: r.icon,
          label: r.label,
          active: current == r.dest,
          accent: accent,
          badge: r.dest == NavDestination.review ? reviewCount : 0,
          status: r.dest == NavDestination.server ? mac : null,
          onTap: () => go(r.dest),
        );

    // Ink, not Container: the colour goes on the Material, so the rows'
    // InkWell hover and focus highlights show above it.
    return Ink(
      width: 232,
      color: context.scheme.bgRaised,
      child: Column(
        children: [
          // Room for the traffic lights.
          const SizedBox(height: 28),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Row(children: [
              SpinRackMark(
                size: 28,
                accent: accent,
                background: const Color(0xFF1B1720),
                radius: 7,
              ),
              const SizedBox(width: 10),
              Text(wordmarkText,
                  style: AppTheme.wordmarkStyle(
                    ComicTokens.watch(ref, context, accent),
                    fontSize: 17,
                  ).copyWith(color: context.scheme.tx)),
            ]),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final r in _rows.take(2))
                  if (!hidden.contains(r.dest)) navRow(r),
                const SizedBox(height: 16),
                const _GroupHeader('Library'),
                for (final r in _rows.skip(2))
                  if (!hidden.contains(r.dest)) navRow(r),
                if (collections.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const _GroupHeader('Collections'),
                  for (final c in collections)
                    _FilterRow(
                      label: c.name,
                      dotColor: _parseColor(c.color, accent),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref
                            .read(navigationProvider.notifier)
                            .go(NavDestination.library);
                        ref.read(activeCollectionProvider.notifier).select(c.id);
                        ref.read(librarySmartFilterProvider.notifier).clear();
                      },
                    ),
                ],
                if (smartFilters.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const _GroupHeader('Smart lists'),
                  for (final f in smartFilters)
                    _FilterRow(
                      label: f.name,
                      dotColor: _parseColor(f.color, accent),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref
                            .read(navigationProvider.notifier)
                            .go(NavDestination.library);
                        ref.read(librarySmartFilterProvider.notifier).select(f.id);
                      },
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Color _parseColor(String hex, Color fallback) {
    final value = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    return hex.replaceFirst('#', '').length == 6 && value != null
        ? Color(0xFF000000 | value)
        : fallback;
  }
}

class _NavRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final int badge;

  /// The Server row's dot; null shows none.
  final MacServerStatus? status;
  final VoidCallback onTap;
  const _NavRow({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.badge,
    this.status,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? accent : context.scheme.t2;
    // InkWell, not GestureDetector: Tab/Space reach the row on the Mac.
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 34,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: color)),
          ),
          if (status case final st?)
            Semantics(
              label: st.state,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: macServerColor(context, st),
                ),
              ),
            ),
          if (badge > 0)
            Text('$badge',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.scheme.t3)),
        ]),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  final String label;
  const _GroupHeader(this.label);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
        child: Text(label,
            style: context.sectionHeader.copyWith(fontSize: 12)),
      );
}

class _FilterRow extends StatelessWidget {
  final String label;
  final Color dotColor;
  final VoidCallback onTap;
  const _FilterRow(
      {required this.label, required this.dotColor, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 28,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(color: dotColor, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: context.scheme.t2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }
}
