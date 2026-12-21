import 'package:flutter/services.dart';

import '../config/platform.dart';

/// Where "What would make Pro worth it?" on the Pro sheet writes to. The app
/// has no analytics, so this is how we hear why people don't buy.
const proFeedbackAddress = 'ryan@getgutter.app';
const proFeedbackSubject = 'What would make SpinRack Pro worth it?';

/// The mail link. Spaces are %20, not +: Mail shows a + as a plus.
String get proFeedbackMailto =>
    'mailto:$proFeedbackAddress?subject=${Uri.encodeComponent(proFeedbackSubject)}';

/// The link opens Mail through the iOS-only `open_url` channel; Android and
/// the Mac (where Pro is always on) don't show it.
bool get showsProFeedback => !isAndroid && !isMac;

const _openUrl = MethodChannel('app.comic_reader/open_url');

/// Opens a new mail to [proFeedbackAddress]. False when nothing opened it
/// (no mail app set up), so the caller can show the address instead.
Future<bool> sendProFeedback() async {
  try {
    return await _openUrl.invokeMethod<bool>('open', proFeedbackMailto) ??
        false;
  } catch (_) {
    return false;
  }
}
