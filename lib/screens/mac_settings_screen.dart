import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../models/reader_settings.dart';
import '../providers/accent_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/providers.dart';
import '../providers/scheme_provider.dart';
import '../providers/settings_provider.dart';
import '../services/mac_server.dart';
import '../services/reading_server.dart';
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

/// Read again each time the screen opens, and on coming back from another app
/// (Claude, say), for when Claude last used it.
final _readingServerProvider = FutureProvider.autoDispose((ref) {
  final back = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(back.dispose);
  return ref.watch(macServerClientProvider).readingServer();
}, retry: (_, _) => null);

/// Makes the client for one check of a reading server. Tests override it.
final readingHttpProvider =
    Provider<http.Client Function()>((_) => http.Client.new);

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
    final readingState = ref.watch(_readingServerProvider);
    final reading = readingState.hasError ? null : readingState.value;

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

    Future<void> removeReading() async {
      await _run(context, mac.removeReadingServer,
          failed: "Couldn't remove the reading server. Try again.");
      if (context.mounted) ref.invalidate(_readingServerProvider);
    }

    Future<void> flip(Future<void> Function() change) async {
      await _run(context, change,
          failed: "Couldn't change that. Try again.");
      if (context.mounted) ref.invalidate(_readingServerProvider);
    }

    Future<void> connectClaude() async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await mac.connectClaude();
      } catch (e) {
        debugPrint('mac settings: $e');
        final code = e is PlatformException ? e.code : null;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(code == 'noClaude'
              ? SnackBar(
                  content: const Text("Claude isn't installed on this Mac."),
                  // Not kept until pressed: it would hold back later messages.
                  persist: false,
                  duration: const Duration(seconds: 10),
                  action: SnackBarAction(
                      label: 'Get Claude',
                      onPressed: () =>
                          mac.openUrl('https://claude.ai/download')),
                )
              : SnackBar(
                  content: Text(
                      (code == 'moveLCS' ? (e as PlatformException).message : null) ??
                          "Couldn't connect Claude. Try again.")));
      }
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
              group('Claude', [
                _Row(
                  label: 'Reading server',
                  sub: readingState.hasError
                      ? "Couldn't read the reading server."
                      : reading?.url == null
                          ? null
                          : '${reading!.url}\n${_connected(reading)}',
                  trailing: [
                    if (reading?.url == null) ...[
                      if (!readingState.hasError) const _Value('Not set'),
                    ] else
                      TextButton(
                          onPressed: removeReading, child: const Text('Remove')),
                    TextButton(
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                _ReadingServerDialog(initial: reading?.url ?? '')),
                        child: const Text('Change…')),
                  ],
                ),
                _Row(
                  label: 'Connect Claude',
                  // LCS can't tell whether Claude installed it, so it never says so.
                  sub: [
                    'Claude asks before it installs.',
                    if (!readingState.hasError)
                      _lastUsed(context, reading?.lastUsed),
                  ].join('\n'),
                  trailing: [
                    TextButton(
                        onPressed:
                            reading?.url != null && reading!.passwordReadable
                                ? connectClaude
                                : null,
                        child: const Text('Connect…')),
                  ],
                ),
                SettingsToggleRow(
                  label: 'Let Claude add to your queues',
                  sub: 'Claude asks you first, one series at a time.',
                  value: reading?.queuesAllowed ?? false,
                  onChanged: reading?.url == null
                      ? null
                      : (on) => flip(() => mac.setQueuesAllowed(on)),
                ),
                SettingsToggleRow(
                  label: 'Let Claude save matches',
                  sub:
                      'Claude asks you first. Saving can also change your comic files.',
                  value: reading?.matchesAllowed ?? false,
                  onChanged: reading?.url == null
                      ? null
                      : (on) => flip(() => mac.setMatchesAllowed(on)),
                ),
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

String _connected(MacReadingServer s) => s.passwordReadable
    ? 'Connected. ${s.issuesRead ?? 0} '
        '${s.issuesRead == 1 ? 'issue' : 'issues'} read.'
    : "LCS can't read the saved password. Save it again.";

String _lastUsed(BuildContext context, DateTime? used) {
  if (used == null) return 'Not used yet.';
  final now = clock.now();
  final day = DateUtils.isSameDay(used, now)
      ? 'today'
      : DateUtils.isSameDay(used, DateUtils.addDaysToDate(now, -1))
          ? 'yesterday'
          : 'on ${MaterialLocalizations.of(context).formatShortDate(used)}';
  return 'Claude last used this $day at '
      '${TimeOfDay.fromDateTime(used).format(context)}.';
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

/// Asks for the reading server's address and password, and saves them only once
/// that server took them. Closing it, or Cancel, ends a running check.
class _ReadingServerDialog extends ConsumerStatefulWidget {
  final String initial;
  const _ReadingServerDialog({required this.initial});

  @override
  ConsumerState<_ReadingServerDialog> createState() =>
      _ReadingServerDialogState();
}

class _ReadingServerDialogState extends ConsumerState<_ReadingServerDialog> {
  late final _url = TextEditingController(text: widget.initial);
  final _password = TextEditingController();
  final _urlFocus = FocusNode(), _passwordFocus = FocusNode();
  String? _error;

  /// The running check's; null when none is. An answer for another is ignored.
  http.Client? _client;
  bool _saving = false;
  bool get _busy => _client != null || _saving;

  @override
  void dispose() {
    _endCheck();
    _url.dispose();
    _password.dispose();
    _urlFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  /// Back to the form, saying [error], with the cursor in [field].
  void _edit(FocusNode field, [String? error]) {
    setState(() {
      _client = null;
      _saving = false;
      _error = error;
    });
    // The fields can take focus again only once they're rebuilt.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Not from under a screen the menu bar opened.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        field.requestFocus();
      }
    });
  }

  void _endCheck() {
    _client?.close();
    _client = null;
  }

  void _cancelCheck() {
    if (_saving) return;
    _endCheck();
    _edit(_urlFocus);
  }

  Future<void> _check() async {
    if (_busy) return;
    final url = normalizeReadingUrl(_url.text);
    final password = _password.text;
    if (url == null) {
      return _edit(_urlFocus, 'Enter an address like http://homelab:8080.');
    }
    if (password.isEmpty) return _edit(_passwordFocus, 'Enter a password.');
    final client = ref.read(readingHttpProvider)();
    setState(() {
      _client = client;
      _error = null;
    });
    final result = await checkReadingServer(client, url, password);
    if (_client != client) return; // cancelled, which closed it
    client.close();
    switch (result.problem) {
      case ReadingProblem.password:
        return _edit(_passwordFocus, 'The reading server refused the password.');
      case ReadingProblem.unreachable:
        return _edit(
            _urlFocus,
            "Can't reach your reading server at $url. Is the Mac on your home "
            'network or Tailscale?');
      case ReadingProblem.notComics:
        return _edit(_urlFocus, "$url answered, but it isn't a comic server.");
      case null:
    }
    setState(() {
      _client = null;
      _saving = true;
    });
    var saved = false;
    try {
      await ref
          .read(macServerClientProvider)
          .setReadingServer(url, password, result.issuesRead!);
      saved = true;
    } catch (e) {
      debugPrint('mac settings: $e');
    }
    if (!mounted) return;
    // After a failure too: the old server may have lost its password.
    ref.invalidate(_readingServerProvider);
    // The menu bar stays live: it can have opened a screen over this form, or
    // closed the form.
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (!saved) {
      return _edit(_urlFocus, "Couldn't save the reading server. Try again.");
    }
    route.isCurrent
        ? Navigator.pop(context)
        : Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    final note = TextStyle(fontSize: 13, color: context.scheme.t2);
    void typed(String _) => setState(() => _error = null);
    return PopScope(
      // Esc cancels a running check first, then closes.
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) {
        // Closed by a menu command: before the fade out ends.
        popped ? _endCheck() : _cancelCheck();
      },
      child: AlertDialog(
        backgroundColor: context.scheme.s1,
        scrollable: true,
        title: const Text('Reading server'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'The comic server your iPad reads from. Claude will see your '
                  "series, issues and reading history. They're sent to "
                  'Anthropic when you ask Claude about them.',
                  style: note),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                focusNode: _urlFocus,
                enabled: !_busy,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                style: TextStyle(color: context.scheme.tx),
                decoration: const InputDecoration(labelText: 'Address'),
                onChanged: typed,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                focusNode: _passwordFocus,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                style: TextStyle(color: context.scheme.tx),
                decoration: const InputDecoration(labelText: 'Password'),
                onChanged: typed,
                onSubmitted: (_) => _check(),
              ),
              if (normalizeReadingUrl(_url.text)?.startsWith('http:') ??
                  false) ...[
                const SizedBox(height: 12),
                Text("The password isn't encrypted on the network.",
                    style: note),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(error,
                      style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.error)),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: _saving
                  ? null
                  : _client != null
                      ? _cancelCheck
                      : () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _busy ? null : _check,
              child: Text(_busy ? 'Checking…' : 'Check and Save')),
        ],
      ),
    );
  }
}
