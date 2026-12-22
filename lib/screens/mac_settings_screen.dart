import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../models/reader_settings.dart';
import '../providers/accent_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/providers.dart';
import '../providers/scheme_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/reader_settings_form.dart'
    show SettingsGroup, SettingsToggleRow;

/// The server's scan interval as it reports it ('' = only by hand).
final _scheduleProvider = FutureProvider.autoDispose<String>((ref) async {
  final r = await ref
      .watch(apiClientProvider)
      .requestJson('GET', '/admin/scan/schedule');
  return (r as Map)['interval'] as String? ?? '';
}, retry: (_, _) => null);

final _hasKeyProvider = FutureProvider.autoDispose<bool>(
    (ref) => ref.watch(macServerClientProvider).hasComicVineKey(),
    retry: (_, _) => null);

/// The only intervals the server takes; '' is sent as 'off'.
const _intervals = {
  '': 'Only when I ask',
  '30m0s': 'Every 30 minutes',
  '1h0m0s': 'Every hour',
  '6h0m0s': 'Every 6 hours',
  '24h0m0s': 'Every day',
};

/// Settings on the Mac (⌘,): only what LCS has. Folders and the server's state
/// are on the Server page; About, Privacy and Licenses are in the LCS menu.
class MacSettingsScreen extends ConsumerWidget {
  const MacSettingsScreen({super.key});

  /// Runs [action]; if it fails, says [failed], or the Mac side's own message.
  static Future<bool> _run(BuildContext context, Future<void> Function() action,
      {String? failed}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      return true;
    } catch (e) {
      debugPrint('mac settings: $e');
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(failed ??
                (e is PlatformException ? e.message : null) ??
                "That didn't work. Try again.")));
      return false;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(macServerProvider);
    final mac = ref.watch(macServerClientProvider);
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final reader = ref.watch(settingsProvider).value;
    final hasKey = ref.watch(_hasKeyProvider).value ?? false;

    Widget group(String title, List<Widget> rows) =>
        SettingsGroup(title: title, accent: accent, children: rows);

    Future<void> changePassword() async {
      final v = await _ask(context,
          title: 'Change the password?',
          note: 'Every connected device needs the new password before it can '
              'read again. The server restarts.',
          action: 'Change Password',
          check: (v) => v.trim().isEmpty ? 'Enter a password.' : null);
      if (v == null || v == s?.password || !context.mounted) return;
      await _run(context, () => mac.setPassword(v));
    }

    Future<void> changePort() async {
      final v = await _ask(context,
          title: 'Change the port?',
          note: 'Every connected device needs the new address before it can '
              'read again. The server restarts.',
          action: 'Change Port',
          initial: '${s?.port ?? ''}',
          check: (v) => _port(v) == null ? 'Enter a port from 1 to 65535.' : null);
      final port = v == null ? null : _port(v);
      if (port == null || port == s?.port || !context.mounted) return;
      await _run(context, () => mac.setPort(port));
    }

    Future<void> saveKey(String key) async {
      await _run(context, () => mac.setComicVineKey(key),
          failed: "Couldn't save the key. Try again.");
      ref.invalidate(_hasKeyProvider);
    }

    Future<void> changeKey() async {
      final v = await _ask(context,
          title: 'ComicVine API Key',
          note: 'Fills in series details like publisher, years and creators. '
              'The server restarts.',
          action: 'Save',
          check: (v) => v.trim().isEmpty ? 'Enter a key.' : null);
      if (v != null && context.mounted) await saveKey(v.trim());
    }

    // From the latest settings, so a change made meanwhile isn't undone.
    void saveReader(ReaderSettings Function(ReaderSettings) change) {
      final now = ref.read(settingsProvider).value;
      if (now != null) ref.read(settingsProvider.notifier).save(change(now));
    }

    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 40),
            children: [
              Row(children: [
                if (Navigator.canPop(context))
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.arrow_back_ios_rounded,
                        size: 18, color: context.scheme.t2),
                  ),
                const Text('Settings', style: AppTheme.titleLarge),
              ]),
              group('General', [
                SettingsToggleRow(
                  label: 'Start $appName when I log in',
                  value: s?.launchAtLogin ?? false,
                  onChanged: (on) =>
                      _run(context, () => mac.setLaunchAtLogin(on)),
                ),
                _Choice(
                  label: 'Theme',
                  value: ref.watch(schemeProvider),
                  options: const {
                    SchemeId.oledBlack: 'OLED Black',
                    SchemeId.sepiaPaper: 'Sepia Paper',
                  },
                  onChanged: ref.read(schemeProvider.notifier).select,
                ),
                _Row(label: 'Accent color', trailing: [
                  for (final e in AppTheme.accentPresets.entries)
                    _Swatch(
                      name: e.key,
                      color: e.value,
                      selected: e.value == accent,
                      onTap: () =>
                          ref.read(accentProvider.notifier).selectPreset(e.key),
                    ),
                ]),
              ]),
              group('Server', [
                _Row(label: 'Password', trailing: [
                  TextButton(
                      onPressed: s == null ? null : changePassword,
                      child: const Text('Change…')),
                ]),
                _Row(label: 'Port', trailing: [
                  if (s != null) _Value('${s.port}'),
                  TextButton(
                      onPressed: s == null ? null : changePort,
                      child: const Text('Change…')),
                ]),
              ]),
              group('Metadata', [
                _Row(label: 'ComicVine API key', trailing: [
                  _Value(hasKey ? 'Set' : 'Not set'),
                  if (hasKey)
                    TextButton(
                        onPressed: () => saveKey(''),
                        child: const Text('Remove')),
                  TextButton(onPressed: changeKey, child: const Text('Change…')),
                ]),
                _Row(
                  label: 'Matching data',
                  sub: s?.matchingData ??
                      'Off. With a matching data file, the Inbox lists series '
                          'to check.',
                  trailing: [
                    if (s?.matchingData != null)
                      TextButton(
                          onPressed: () => _run(context, mac.clearMatchingData),
                          child: const Text('Remove')),
                    TextButton(
                        onPressed: () => _run(context, mac.chooseMatchingData),
                        child: const Text('Choose…')),
                  ],
                ),
                if (s?.isUp ?? false)
                  const _ScheduleRow()
                else
                  const _Row(
                      label: _ScheduleRow.label,
                      sub: 'Available while the server is running.'),
              ]),
              group('Reader', [
                // Until they load, a save would write defaults over the rest.
                if (reader == null)
                  const _Row(label: 'Loading…')
                else ...[
                  _Choice(
                    label: 'Page layout',
                    value: reader.readingMode == 'scroll'
                        ? 'scroll'
                        : reader.pageLayout,
                    options: const {
                      'single': 'Single Page',
                      'double': 'Two Pages',
                      'scroll': 'Continuous',
                    },
                    onChanged: (v) => saveReader((r) => v == 'scroll'
                        ? r.copyWith(readingMode: 'scroll')
                        : r.copyWith(
                            readingMode: 'page',
                            pageLayout: v,
                            // As in the reader: Two Pages has no zoom steps.
                            zoomMode: v == 'double' ? 'off' : r.zoomMode)),
                  ),
                  _Choice(
                    label: 'Reading direction',
                    sub: 'A series you set in the reader keeps its own.',
                    value: reader.readingDirection,
                    options: const {
                      'ltr': 'Left to right',
                      'rtl': 'Right to left',
                    },
                    onChanged: (v) =>
                        saveReader((r) => r.copyWith(readingDirection: v)),
                  ),
                ],
              ]),
              group('Advanced', [
                _Row(label: 'Server log', trailing: [
                  TextButton(
                      onPressed: () => _run(context, mac.showLogs),
                      child: const Text('Show Logs')),
                ]),
                _Row(
                  label: 'Diagnostics',
                  sub: 'For a problem report. Leaves out your password and '
                      'ComicVine key.',
                  trailing: [
                    TextButton(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        if (await _run(context, mac.copyDiagnostics)) {
                          messenger.showSnackBar(const SnackBar(
                              content: Text('Diagnostics copied.')));
                        }
                      },
                      child: const Text('Copy Diagnostics'),
                    ),
                  ],
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

int? _port(String text) {
  final p = int.tryParse(text.trim());
  return p != null && p >= 1 && p <= 65535 ? p : null;
}

class _ScheduleRow extends ConsumerWidget {
  const _ScheduleRow();
  static const label = 'Scan for new comics';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedule = ref.watch(_scheduleProvider);
    final value = schedule.value;
    if (value == null) {
      return _Row(
        label: label,
        sub: schedule.hasError ? "Couldn't load the schedule." : 'Loading…',
        trailing: [
          if (schedule.hasError)
            TextButton(
                onPressed: () => ref.invalidate(_scheduleProvider),
                child: const Text('Retry')),
        ],
      );
    }
    return _Choice(
      label: label,
      value: value,
      // config.yaml can hold an interval that isn't one of ours.
      options: {if (!_intervals.containsKey(value)) value: value, ..._intervals},
      onChanged: (v) async {
        final saved = await MacSettingsScreen._run(
          context,
          () => ref.read(apiClientProvider).requestJson(
              'PUT', '/admin/scan/schedule',
              body: {'interval': v.isEmpty ? 'off' : v}),
          failed: "Couldn't change the scan schedule.",
        );
        if (saved && context.mounted) ref.invalidate(_scheduleProvider);
      },
    );
  }
}

/// A label (with an optional line under it) and its controls.
class _Row extends StatelessWidget {
  final String label;
  final String? sub;
  final List<Widget> trailing;
  const _Row({required this.label, this.sub, this.trailing = const []});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: context.scheme.tx)),
                  if (sub case final sub?)
                    Text(sub,
                        style:
                            TextStyle(fontSize: 12, color: context.scheme.t3)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ...trailing,
          ]),
        ),
      );
}

class _Value extends StatelessWidget {
  final String text;
  const _Value(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(text,
            style: TextStyle(fontSize: 14, color: context.scheme.t2)),
      );
}

/// A row with a pop-up menu of [options] (value → name).
class _Choice<T> extends StatelessWidget {
  final String label;
  final String? sub;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  const _Choice({
    required this.label,
    this.sub,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => _Row(label: label, sub: sub, trailing: [
        DropdownButton<T>(
          value: value,
          underline: const SizedBox.shrink(),
          dropdownColor: context.scheme.s2,
          style: TextStyle(fontSize: 14, color: context.scheme.tx),
          items: [
            for (final e in options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v is T && v != value) onChanged(v);
          },
        ),
      ]);
}

class _Swatch extends StatelessWidget {
  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: '${name.replaceAll('-', ' ')} accent',
        child: InkResponse(
          onTap: onTap,
          radius: 16,
          child: Container(
            width: 20,
            height: 20,
            margin: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: context.scheme.tx, width: 2)
                  : null,
            ),
          ),
        ),
      );
}

/// Asks for one value, saying first what changing it means ([note]); null when
/// cancelled. [check] returns what's wrong with the text, or null.
Future<String?> _ask(
  BuildContext context, {
  required String title,
  required String note,
  required String action,
  required String? Function(String) check,
  String initial = '',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _AskDialog(
          title: title,
          note: note,
          action: action,
          check: check,
          initial: initial),
    );

class _AskDialog extends StatefulWidget {
  final String title, note, action, initial;
  final String? Function(String) check;
  const _AskDialog({
    required this.title,
    required this.note,
    required this.action,
    required this.check,
    required this.initial,
  });

  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  late final _text = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final error = widget.check(_text.text);
    if (error == null) return Navigator.pop(context, _text.text);
    setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: context.scheme.s1,
        title: Text(widget.title),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.note,
                  style: TextStyle(fontSize: 13, color: context.scheme.t2)),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                style: TextStyle(color: context.scheme.tx),
                decoration: InputDecoration(errorText: _error),
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(onPressed: _submit, child: Text(widget.action)),
        ],
      );
}
