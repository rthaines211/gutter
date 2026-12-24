import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../config/shop_colors.dart';
import '../models/smart_filter.dart';
import '../providers/accent_provider.dart';
import '../providers/collection_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/library_provider.dart';
import '../providers/mac_library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/providers.dart';
import '../providers/review_provider.dart';
import '../providers/smart_filter_provider.dart';
import '../services/mac_server.dart';
import 'lcs_mark.dart';
import 'shop_parts.dart';
import 'smart_filter_editor.dart';

/// The Server row's dot: green while serving, amber when something needs
/// fixing, grey when stopped.
Color macServerColor(MacServerStatus s) {
  final needsFixing = s.problem != null ||
      s.folders.any((f) => !f.online) ||
      (!s.isUp && s.detail.isNotEmpty);
  return needsFixing
      ? AppTheme.amber
      : s.isUp
          ? AppTheme.green
          : ShopColors.onSideDim;
}

/// Whether the desktop sidebar shows. Not persisted.
class SidebarVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void toggle() => state = !state;
}

final sidebarVisibleProvider =
    NotifierProvider<SidebarVisibleNotifier, bool>(SidebarVisibleNotifier.new);

/// Its width; `MacTitleBar` paints the title bar above it to match.
const desktopSidebarWidth = 196.0;

/// Opens the smart list editor, on [existing] or a new one.
Future<void> editSmartList(BuildContext context, [SmartFilter? existing]) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SmartFilterEditor(existing: existing),
    );

/// The Mac window's sidebar, ink in both themes: the server (with its state),
/// the Inbox, Series and its views, collections and smart lists.
class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final current = ref.watch(navigationProvider);
    final online = ref.watch(connectivityProvider);
    final hidden = {
      ...ref.watch(hiddenDestinationsProvider),
      if (!online) ...onlineOnlyDestinations,
    };
    final features = ref.watch(libraryFeaturesProvider);
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final collections =
        features ? ref.watch(collectionsProvider).value ?? const [] : const [];
    final smartLists = features
        ? ref.watch(smartFilterListProvider).value ?? const <SmartFilter>[]
        : const <SmartFilter>[];
    final all = ref.watch(allSeriesProvider);

    // Which view of Series is on, so exactly one row is selected.
    final inSeries = current == NavDestination.library;
    final smart = ref.watch(librarySmartFilterProvider);
    final collection = ref.watch(activeCollectionProvider);
    final status = ref.watch(libraryFilterProvider.select((f) => f.status));
    final plain = inSeries && smart == 'all' && collection == null;

    void tap(VoidCallback go) {
      HapticFeedback.selectionClick();
      go();
    }

    Widget view(IconData icon, String label, String value, int count) => _Row(
          icon: icon,
          label: label,
          selected: plain && status == value,
          count: count,
          onTap: () => tap(() => showSeries(ref, status: value)),
        );

    // Ink, not Container: the colour goes on the Material, so the rows'
    // InkWell hover and focus highlights show above it.
    return Ink(
      width: desktopSidebarWidth,
      color: c.side,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 18, 10, 16),
        children: [
          Semantics(
            label: macAppFullName,
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 0, 18),
              child: Row(children: [
                const LcsMark(size: 38),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(appName,
                          style: const TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                              height: 1.1,
                              color: ShopColors.onSide)),
                      const SizedBox(height: 2),
                      const Text('Local Comic Server',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11.5, color: ShopColors.onSideDim)),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          if (!hidden.contains(NavDestination.server))
            _Row(
              icon: Icons.dns_outlined,
              label: 'Server',
              selected: current == NavDestination.server,
              status: ref.watch(macServerProvider),
              onTap: () => tap(() => ref
                  .read(navigationProvider.notifier)
                  .go(NavDestination.server)),
            ),
          if (!hidden.contains(NavDestination.review))
            _Row(
              icon: Icons.inbox_outlined,
              label: 'Inbox',
              selected: current == NavDestination.review,
              count: ref.watch(reviewCountProvider),
              onTap: () => tap(() => ref
                  .read(navigationProvider.notifier)
                  .go(NavDestination.review)),
            ),
          view(Icons.auto_stories_outlined, 'Series', 'all', all.length),
          view(Icons.contrast_rounded, 'In Progress', 'in_progress',
              all.where((s) => s.isInProgress).length),
          view(Icons.circle_outlined, 'Unread', 'unread',
              all.where((s) => s.isUnread).length),
          if (collections.isNotEmpty) ...[
            const _GroupHeader('Collections'),
            for (final k in collections)
              _Row(
                dot: _parseColor(k.color, accent),
                label: k.name,
                selected: inSeries && smart == 'all' && collection == k.id,
                onTap: () => tap(() => showSeries(ref, collection: k.id)),
              ),
          ],
          if (smartLists.isNotEmpty) ...[
            const _GroupHeader('Smart Lists'),
            for (final f in smartLists)
              _Row(
                dot: _parseColor(f.color, accent),
                label: f.name,
                selected: inSeries && smart == 'smart:${f.id}',
                onTap: () => tap(() => showSeries(ref, smartList: f.id)),
                onMenu: (at) => _smartListMenu(context, ref, f, at),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _smartListMenu(
      BuildContext context, WidgetRef ref, SmartFilter list, Offset at) async {
    final choice = await showShopMenu(context, at, const [
      ShopMenuItem('edit', 'Edit…'),
      ShopMenuItem('delete', 'Delete…'),
    ]);
    if (!context.mounted) return;
    if (choice == 'edit') await editSmartList(context, list);
    if (choice != 'delete' || !context.mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.scheme.s1,
        title: Text('Delete “${list.name}”?'),
        content: const Text('Its series stay in your library.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    await ref.read(smartFilterNotifierProvider.notifier).delete(list.id);
    if (ref.read(librarySmartFilterProvider) == 'smart:${list.id}') {
      ref.read(librarySmartFilterProvider.notifier).clear();
    }
  }

  static Color _parseColor(String hex, Color fallback) {
    final value = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    return hex.replaceFirst('#', '').length == 6 && value != null
        ? Color(0xFF000000 | value)
        : fallback;
  }
}

class _Row extends ConsumerWidget {
  /// A row has an icon, or a collection's [dot].
  final IconData? icon;
  final Color? dot;
  final String label;
  final bool selected;

  /// Shown at the end unless it's 0.
  final int count;

  /// The Server row's dot; null shows none.
  final MacServerStatus? status;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;
  const _Row({
    this.icon,
    this.dot,
    required this.label,
    required this.selected,
    this.count = 0,
    this.status,
    required this.onTap,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final ink = selected ? ShopColors.onSide : ShopColors.onSideDim;
    // InkWell, not GestureDetector: Tab/Space reach the row on the Mac.
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: InkWell(
          onTap: onTap,
          onSecondaryTapUp:
              onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          borderRadius: BorderRadius.circular(8),
          hoverColor: Colors.white.withValues(alpha: 0.05),
          focusColor: c.sideAccent.withValues(alpha: 0.35),
          child: Ink(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? c.sideSelected : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              SizedBox(
                width: 17,
                child: icon != null
                    ? Icon(icon, size: 17, color: selected ? c.sideAccent : ink)
                    : Center(child: _Dot(dot ?? c.sideAccent)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: ink)),
              ),
              if (status case final st?)
                Semantics(
                  label: st.state,
                  child: _Dot(macServerColor(st)),
                ),
              if (count > 0)
                Text('$count',
                    style: const TextStyle(
                        fontSize: 12, color: ShopColors.onSideDim)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);

  @override
  Widget build(BuildContext context) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );
}

class _GroupHeader extends StatelessWidget {
  final String label;
  const _GroupHeader(this.label);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 5),
        child: Text(label,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShopColors.onSideDim)),
      );
}
