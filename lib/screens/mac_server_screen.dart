import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../providers/accent_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/review_provider.dart';
import '../services/mac_server.dart';
import '../widgets/desktop_sidebar.dart' show macServerColor;

enum ServerProblemKind { offline, port, crash, other, review }

/// One row under "Needs attention"; its [kind] decides the button.
class ServerProblem {
  final ServerProblemKind kind;
  final String title;
  final String? line;
  final int? suggestedPort;
  const ServerProblem(this.kind, this.title, {this.line, this.suggestedPort});
}

/// What needs fixing, most urgent first; empty when all is well.
List<ServerProblem> serverProblems(MacServerStatus s, int reviewCount) {
  final offline = [
    for (final f in s.folders)
      if (!f.online)
        ServerProblem(ServerProblemKind.offline, '${f.path} is offline',
            line: switch (s.state) {
              'offline' =>
                'Connect it, then retry. No comics are being served.',
              'stopped' => 'Connect it, then retry.',
              _ => "Its series stay listed, but their issues don't open until "
                  "it's back. Your other folders are still being served.",
            }),
  ];
  final stopped = s.state == 'stopped' && s.folders.isNotEmpty;
  return [
    ...offline,
    if (s.suggestedPort case final port?)
      ServerProblem(ServerProblemKind.port, s.detail, suggestedPort: port)
    else if (s.problem == 'crash')
      ServerProblem(ServerProblemKind.crash, 'The server stopped unexpectedly',
          line: s.detail)
    else if (stopped && s.detail.isNotEmpty)
      ServerProblem(ServerProblemKind.other, s.detail),
    if (reviewCount > 0)
      ServerProblem(
          ServerProblemKind.review,
          reviewCount == 1
              ? '1 series needs a look'
              : '$reviewCount series need a look'),
  ];
}

/// The Mac window's first page: is the server working, what needs fixing, how
/// to connect a device, and the comics folders.
class MacServerScreen extends ConsumerWidget {
  const MacServerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(macServerProvider);
    final problems = s == null
        ? const <ServerProblem>[]
        : serverProblems(s, ref.watch(reviewCountProvider));
    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 40),
            children: [
              const Text('Server', style: AppTheme.titleLarge),
              const SizedBox(height: 16),
              if (s == null)
                Text('Checking the server…',
                    style: TextStyle(fontSize: 14, color: context.scheme.t2))
              else ...[
                _StatusCard(status: s),
                if (problems.isNotEmpty)
                  _Section('Needs attention', [
                    for (final p in problems) _ProblemRow(problem: p),
                  ]),
                _Section('Connect a device', [_Connect(status: s)]),
                _Section('Folders', [
                  for (final f in s.folders) _FolderRow(folder: f),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          ref.read(macServerClientProvider).addFolder(),
                      icon: const Icon(Icons.create_new_folder_outlined,
                          size: 16),
                      label: const Text('Add Folder…'),
                    ),
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A titled card, its [rows] split by hairlines.
class _Section extends StatelessWidget {
  final String title;
  final List<Widget> rows;
  const _Section(this.title, this.rows);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(title,
                  style: context.sectionHeader.copyWith(fontSize: 13)),
            ),
            _Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0)
                      Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: context.scheme.borderFaint),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: r,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => Material(
        color: context.scheme.s1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.r12),
          side: BorderSide(color: context.scheme.borderFaint, width: 0.5),
        ),
        child: child,
      );
}

class _StatusCard extends ConsumerWidget {
  final MacServerStatus status;
  const _StatusCard({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = status;
    final sc = context.scheme;
    final mac = ref.read(macServerClientProvider);
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final scanning = s.state == 'scanning';
    final line = switch (s.state) {
      'running' => 'Your devices can read from this Mac.',
      'scanning' => s.total > 0
          ? '${s.scanned} of ${s.total} scanned. You can read while it works.'
          : 'Looking through your comics folders.',
      'starting' => 'Starting the server…',
      'offline' => 'Stopped until a comics folder is back.',
      _ => s.folders.isEmpty
          ? 'Add a comics folder to start the server.'
          : 'Your devices can\'t read from this Mac right now.',
    };
    return _Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: macServerColor(context, s)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_capitalized(s.state),
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: sc.tx)),
                    const SizedBox(height: 2),
                    Text(line, style: TextStyle(fontSize: 13, color: sc.t2)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (s.state == 'stopped')
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: accent),
                  onPressed: s.folders.isEmpty ? null : mac.start,
                  child: const Text('Start'),
                )
              else ...[
                if (s.isUp)
                  TextButton(
                      onPressed: mac.restart, child: const Text('Restart')),
                TextButton(onPressed: mac.stop, child: const Text('Stop')),
              ],
            ]),
            if (scanning) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: s.total > 0 ? s.scanned / s.total : null,
                minHeight: 4,
                color: accent,
                backgroundColor: sc.s2,
                borderRadius: BorderRadius.circular(2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _capitalized(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _ProblemRow extends ConsumerWidget {
  final ServerProblem problem;
  const _ProblemRow({required this.problem});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sc = context.scheme;
    final mac = ref.read(macServerClientProvider);
    final p = problem;
    final (label, onPressed) = switch (p.kind) {
      ServerProblemKind.offline => ('Retry', mac.retry),
      ServerProblemKind.port => (
          'Use port ${p.suggestedPort}',
          () async {
            await mac.setPort(p.suggestedPort!);
            await mac.start();
          }
        ),
      ServerProblemKind.crash ||
      ServerProblemKind.other =>
        ('Show Logs', mac.showLogs),
      ServerProblemKind.review => (
          'Review',
          () async =>
              ref.read(navigationProvider.notifier).go(NavDestination.review)
        ),
    };
    final review = p.kind == ServerProblemKind.review;
    return Row(children: [
      Icon(review ? Icons.inbox_rounded : Icons.warning_amber_rounded,
          size: 18, color: review ? sc.t2 : AppTheme.amber),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.title, style: TextStyle(fontSize: 14, color: sc.tx)),
            if (p.line case final line? when line.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(line, style: TextStyle(fontSize: 12, color: sc.t2)),
              ),
          ],
        ),
      ),
      const SizedBox(width: 12),
      TextButton(onPressed: onPressed, child: Text(label)),
    ]);
  }
}

/// The address, QR code and password a device needs. It never claims that one
/// is connected: the server doesn't track devices.
class _Connect extends ConsumerStatefulWidget {
  final MacServerStatus status;
  const _Connect({required this.status});

  @override
  ConsumerState<_Connect> createState() => _ConnectState();
}

class _ConnectState extends ConsumerState<_Connect> {
  bool _showPassword = false;
  String? _qrFor;
  Future<Uint8List>? _qr;

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final sc = context.scheme;
    Widget note(String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(text, style: TextStyle(fontSize: 13, color: sc.t2)),
        );
    if (!s.isUp) return note('Start the server to connect a device.');
    final address = s.urls.where((u) => !u.contains('//127.0.0.1')).firstOrNull;
    if (address == null) {
      return note("This Mac isn't on a network right now. Connect it to Wi-Fi "
          'to read on your devices.');
    }
    if (address != _qrFor) {
      _qrFor = address;
      _qr = ref.read(macServerClientProvider).qrCode(address);
    }

    Widget field(String label, String value, List<Widget> actions) =>
        Row(children: [
          SizedBox(
            width: 80,
            child: Text(label, style: TextStyle(fontSize: 13, color: sc.t3)),
          ),
          Expanded(
            child: SelectableText(value,
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600, color: sc.tx)),
          ),
          ...actions,
        ]);
    TextButton copy(String v) => TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: v)),
          child: const Text('Copy'),
        );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              note('In SpinRack on your iPad or iPhone, add a server with this '
                  'address and password.'),
              field('Address', address, [copy(address)]),
              field('Password', _showPassword ? s.password : '••••••', [
                TextButton(
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                  child: Text(_showPassword ? 'Hide' : 'Show'),
                ),
                copy(s.password),
              ]),
            ],
          ),
        ),
        const SizedBox(width: 20),
        FutureBuilder<Uint8List>(
          future: _qr,
          builder: (_, snap) => Container(
            width: 132,
            height: 132,
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(6),
            color: Colors.white,
            child: snap.hasData
                ? Image.memory(snap.data!,
                    filterQuality: FilterQuality.none,
                    semanticLabel: 'QR code for the server address')
                : null,
          ),
        ),
      ],
    );
  }
}

class _FolderRow extends ConsumerWidget {
  final MacFolder folder;
  const _FolderRow({required this.folder});

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.scheme.s1,
        title: const Text('Remove this folder?'),
        content: Text('Its series leave the library on this Mac and on your '
            "devices. Your files aren't touched.\n\n${folder.path}"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (yes == true) {
      await ref.read(macServerClientProvider).removeFolder(folder.path);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sc = context.scheme;
    Widget pill(String text, [Color? color]) => Padding(
          padding: const EdgeInsets.only(left: 10),
          child:
              Text(text, style: TextStyle(fontSize: 12, color: color ?? sc.t3)),
        );
    return Row(children: [
      Icon(Icons.folder_outlined, size: 18, color: sc.t2),
      const SizedBox(width: 12),
      Expanded(
        child: Text(folder.path,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: sc.tx)),
      ),
      if (folder.hasComics == false) pill('No comics found'),
      if (!folder.writable) pill('Read-only'),
      folder.online ? pill('Online') : pill('Offline', AppTheme.amber),
      IconButton(
        tooltip: 'Remove',
        icon: Icon(Icons.close, size: 16, color: sc.t3),
        onPressed: () => _remove(context, ref),
      ),
    ]);
  }
}
