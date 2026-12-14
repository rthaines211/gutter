import 'package:flutter/services.dart';

/// The quiet paper rustle played when a curl turn completes. Native side
/// (`pageSound` on the `files` channel) respects the silent switch.
class PageSound {
  static const _channel = MethodChannel('app.comic_reader/files');
  static const asset = 'assets/sounds/page_turn.wav';

  static Future<void> play() async {
    try {
      await _channel.invokeMethod<void>('pageSound', asset);
    } on MissingPluginException {
      // No native side (tests, other platforms): stay silent.
    } on PlatformException {
      // Sound is garnish: never break a page turn.
    }
  }
}
