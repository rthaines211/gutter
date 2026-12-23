import 'package:flutter/material.dart';
import '../config/platform.dart';
import '../config/scheme.dart';

/// The App Store's privacy-policy URL; PRIVACY.md holds the same text.
const privacyPolicyUrl =
    'https://github.com/rthaines211/spinrack/blob/main/PRIVACY.md';

const privacyPolicyText =
    'SpinRack collects no data. It talks only to the servers you add, keeps '
    'its settings, reading progress and downloads on your device, and has no '
    'analytics, ads or tracking. Nothing is sent to the developer.\n\n'
    'Questions or problems: open an issue at '
    'https://github.com/rthaines211/spinrack/issues';

/// LCS, the Mac app, runs a server and goes online for more than SpinRack does.
const macPrivacyPolicyText =
    'LCS collects no data. Your comics, library and reading progress stay on '
    'your Mac and on the devices you connect to it. LCS has no analytics, ads '
    'or tracking, and nothing is sent to the developer.\n\n'
    'LCS goes online for these things only:\n\n'
    '• Updates: it asks GitHub whether there is a newer LCS, by itself only if '
    'you allow it.\n'
    '• ComicVine: if you save a ComicVine key, it looks up your series and '
    'issues there.\n'
    '• Claude: if you connect Claude, Claude can read the library and reading '
    'history on the server you choose.\n\n'
    'Questions or problems: open an issue at '
    'https://github.com/rthaines211/spinrack/issues';

/// The policy shown in-app (More → Privacy; on the Mac the LCS menu), as App
/// Review requires.
class PrivacySheet extends StatelessWidget {
  const PrivacySheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Privacy', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            SelectableText(isMac ? macPrivacyPolicyText : privacyPolicyText),
            const SizedBox(height: 16),
            SelectableText(privacyPolicyUrl, style: context.monoCaption),
          ],
        ),
      ),
    );
  }
}
