import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Pick the reader's layout: 'single' | 'double' | 'scroll'.
class ReaderLayoutIntent extends Intent {
  const ReaderLayoutIntent(this.layout);
  final String layout;
}

/// Open the reader's page-jump field.
class GoToPageIntent extends Intent {
  const GoToPageIntent();
}

/// The Mac View menu's reader items. The reader binds the same keys in its
/// own Shortcuts; only the reader handles the intents, so they do nothing
/// elsewhere.
const readerMenuItems = [
  (label: 'Single Page', key: SingleActivator(LogicalKeyboardKey.digit1, meta: true), intent: ReaderLayoutIntent('single')),
  (label: 'Two Pages', key: SingleActivator(LogicalKeyboardKey.digit2, meta: true), intent: ReaderLayoutIntent('double')),
  (label: 'Continuous', key: SingleActivator(LogicalKeyboardKey.digit3, meta: true), intent: ReaderLayoutIntent('scroll')),
  (label: 'Go to Page…', key: SingleActivator(LogicalKeyboardKey.keyG, meta: true), intent: GoToPageIntent()),
];
