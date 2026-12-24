import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/layout_breakpoint.dart';
import '../config/scheme.dart';
import '../config/shop_colors.dart';
import '../providers/mac_first_run_provider.dart';
import 'desktop_sidebar.dart';

/// Colours the window's title bar to continue the page under it: ink over the
/// sidebar and paper over the rest, or one colour where there's no sidebar.
/// `MainFlutterWindow.swift` paints it; the content still starts below the bar,
/// so nothing sits under the window buttons.
class MacTitleBar extends ConsumerStatefulWidget {
  final Widget child;
  const MacTitleBar({super.key, required this.child});

  /// The name of the page in front; null for the shell. Menus and dialogs
  /// don't count.
  static final page = ValueNotifier<String?>(null);

  /// One for the app's life: `ComicReaderApp` rebuilds its observer list, and
  /// a new one wouldn't know the pages already open.
  static final observer = MacPageObserver();

  static const channel = MethodChannel('app.spinrack/window');

  @override
  ConsumerState<MacTitleBar> createState() => _MacTitleBarState();
}

class _MacTitleBarState extends ConsumerState<MacTitleBar> {
  Map<String, Object>? _sent;

  @override
  void initState() {
    super.initState();
    MacTitleBar.page.addListener(_changed);
  }

  @override
  void dispose() {
    MacTitleBar.page.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _send(Map<String, Object> bar) async {
    try {
      await MacTitleBar.channel.invokeMethod('titleBar', bar);
    } on MissingPluginException {
      // Under test, or an older window: the standard title bar stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = MacTitleBar.page.value;
    final sidebar = page == null &&
        LayoutBreakpoint.isDesktop(context) &&
        ref.watch(sidebarVisibleProvider) &&
        ref.watch(macFirstRunProvider) == false;
    final c = ShopColors.watch(ref, context);
    final rest = page == '/reader' ? Colors.black : context.scheme.bg;
    final bar = <String, Object>{
      'split': sidebar ? desktopSidebarWidth : 0.0,
      'left': c.side.toARGB32(),
      'right': rest.toARGB32(),
      'dark': page == '/reader' || context.scheme.dark,
    };
    if (_sent == null || bar.entries.any((e) => _sent![e.key] != e.value)) {
      _sent = bar;
      unawaited(_send(bar));
    }
    return widget.child;
  }
}

/// Keeps [MacTitleBar.page].
class MacPageObserver extends NavigatorObserver {
  final _pages = <PageRoute<dynamic>>[];

  void _update() {
    final top = _pages.isEmpty ? null : _pages.last;
    final name = top == null || top.isFirst
        ? null
        : top.settings.name ?? 'page';
    // After the frame: these callbacks can run mid-build.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => MacTitleBar.page.value = name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) _pages.clear(); // a new navigator
    if (route is! PageRoute) return;
    _pages.add(route);
    _update();
  }

  void _remove(Route<dynamic>? route) {
    if (_pages.remove(route)) _update();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _remove(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute is PageRoute ? _pages.indexOf(oldRoute) : -1;
    if (at < 0) return;
    newRoute is PageRoute ? _pages[at] = newRoute : _pages.removeAt(at);
    _update();
  }
}
