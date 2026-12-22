import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app.dart';
import '../providers/pro_provider.dart';
import '../widgets/pro_sheet.dart';
import 'pro_store.dart';

const alreadyPro = 'You already have SpinRack Pro. There is nothing to buy.';
const ownedNotRestored =
    'You already bought SpinRack Pro. Tap Restore Purchases to unlock it here.';

/// Finishes a Pro purchase started on the App Store (promoted in-app
/// purchase): opens the paywall and starts the purchase on it, so it unlocks,
/// fails and restores the way a purchase in the app does. Store build on iOS
/// only. The native half is ios/Runner/PurchaseIntentBridge.swift.
class PurchaseIntentService {
  PurchaseIntentService(
    this.container, {
    this.channel = const MethodChannel('app.comic_reader/purchase_intent'),
    this.restoreWait = const Duration(seconds: 3),
  });

  final ProviderContainer container;
  final MethodChannel channel;

  /// How long an already bought Pro gets to unlock after the restore call.
  final Duration restoreWait;

  bool _sheetOpen = false;

  /// Call after the first frame: the paywall needs the navigator, and StoreKit
  /// needs a window to show its own sheet over.
  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'intent') unawaited(_onIntent(call.arguments as Map));
    });
    try {
      final waiting = await channel.invokeMethod<Map>('start');
      if (waiting != null) await _onIntent(waiting);
    } on MissingPluginException {
      // No native side (tests): nothing to listen to.
    } on PlatformException catch (e) {
      debugPrint('purchase intent: $e');
    }
  }

  Future<void> _onIntent(Map intent) async {
    if (intent['product'] != proProductId) return;
    final owned = intent['owned'] == true;
    if (owned && !container.read(proProvider)) await _restore();
    final pro = container.read(proProvider);
    if (_sheetOpen && !pro) {
      // The paywall of an earlier, cancelled try is still up: buy on it.
      try {
        await container.read(proProvider.notifier).buy();
      } catch (e) {
        debugPrint('purchase intent: $e');
      }
      return;
    }
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _sheetOpen = true;
    try {
      await showProSheet(
        context,
        reason: pro ? alreadyPro : (owned ? ownedNotRestored : null),
        buyNow: !pro && !owned,
      );
    } finally {
      _sheetOpen = false;
    }
  }

  /// Bought before but not unlocked on this device (a new iPad, a reinstall):
  /// unlock it. The unlock comes on the purchase stream, not from the call.
  Future<void> _restore() async {
    final unlocked = Completer<void>();
    final sub = container.listen(proProvider, (_, pro) {
      if (pro && !unlocked.isCompleted) unlocked.complete();
    });
    try {
      await container.read(proProvider.notifier).restore();
      await unlocked.future.timeout(restoreWait);
    } catch (e) {
      debugPrint('purchase intent: restore: $e');
    } finally {
      sub.close();
    }
  }
}
