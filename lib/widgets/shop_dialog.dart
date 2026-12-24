import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/layout_breakpoint.dart';
import '../config/scheme.dart';
import 'desktop_sidebar.dart';

/// A dialog in the middle of the Mac's page. The middle of the window looks
/// off to the left, because the sidebar takes that side of it.
Future<T?> showShopDialog<T>(BuildContext context, {required WidgetBuilder builder}) =>
    showDialog<T>(
      context: context,
      builder: (_) => Consumer(
        builder: (context, ref, _) => Padding(
          padding: EdgeInsets.only(
              left: LayoutBreakpoint.isDesktop(context) &&
                      ref.watch(sidebarVisibleProvider)
                  ? desktopSidebarWidth
                  : 0),
          // Not the outer context: the dialog's own, so it can pop itself.
          child: Builder(builder: builder),
        ),
      ),
    );

/// [child] on a card of its own, for what the iPad shows as a bottom sheet.
Future<T?> showShopPanel<T>(BuildContext context,
        {required Widget child, double width = 480}) =>
    showShopDialog<T>(
      context,
      builder: (context) => Dialog(
        backgroundColor: context.scheme.s1,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: SizedBox(width: width, child: child),
      ),
    );

/// Asks before something that can't be taken back; true for [action].
Future<bool> confirmShop(BuildContext context,
        {required String title, required String body, required String action}) async =>
    await showShopDialog<bool>(
      context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.scheme.s1,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    ) ??
    false;
