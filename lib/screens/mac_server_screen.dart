import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../config/shop_colors.dart';
import '../models/series.dart';
import '../providers/mac_library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/review_provider.dart';
import '../providers/scan_status_provider.dart';
import '../services/mac_server.dart';
import '../widgets/series_shelves.dart';
import '../widgets/shop_parts.dart';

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

/// The Mac window's first page: the shop's sign says whether the server is
/// open, then what needs fixing, how to connect a device, the comics folders
/// and what came in last.
class MacServerScreen extends ConsumerWidget {
  const MacServerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(macServerProvider);
    final c = ShopColors.watch(ref, context);
    final problems = s == null
        ? const <ServerProblem>[]
        : serverProblems(s, ref.watch(reviewCountProvider));
    return Scaffold(
      backgroundColor: c.bg,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: LayoutBuilder(builder: (context, box) {
            final width = box.maxWidth - 48;
            return ListView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              children: [
                if (s == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 34),
                    child: Text('Checking the server…',
                        style: TextStyle(fontSize: 14, color: c.t2)),
                  )
                else ...[
                  _Sign(status: s, width: width),
                  if (problems.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _NeedsAttention(problems),
                  ],
                  const SizedBox(height: 20),
                  _pair(width, _Connect(status: s), _Folders(folders: s.folders)),
                  _JustIn(width: width),
                ],
              ],
            );
          }),
        ),
      ),
    );
  }

  /// Side by side at the same height, or stacked when that's too tight.
  Widget _pair(double width, Widget left, Widget right) => width < 600
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 20), right])
      : IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 374, child: left),
            const SizedBox(width: 20),
            Expanded(flex: 322, child: right),
          ]),
        );
}

/// The sign's word and line for a server state.
(String, String) _signText(MacServerStatus s) => switch (s.state) {
      'running' => ('Open', 'Your devices can read from this Mac.'),
      'scanning' => (
          'Open',
          s.total > 0
              ? '${s.scanned} of ${s.total} scanned. You can read while it works.'
              : 'Looking through your comics folders.'
        ),
      'starting' => ('Opening', 'Starting the server…'),
      'offline' => ('Closed', 'Stopped until a comics folder is back.'),
      _ => (
          'Closed',
          s.folders.isEmpty
              ? 'Add a comics folder to start the server.'
              : "Your devices can't read from this Mac right now."
        ),
    };

/// "Last scan 6:12 PM." today, "Last scan Dec 22." before that.
String lastScanLine(BuildContext context, DateTime at) {
  final l = MaterialLocalizations.of(context);
  return DateUtils.isSameDay(at, clock.now())
      ? 'Last scan ${TimeOfDay.fromDateTime(at).format(context)}.'
      : 'Last scan ${l.formatShortMonthDay(at)}.';
}

/// The hanging shop sign: open in the accent, closed in ink, with the buttons
/// that change it.
class _Sign extends ConsumerWidget {
  final MacServerStatus status;
  final double width;
  const _Sign({required this.status, required this.width});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = status;
    final c = ShopColors.watch(ref, context);
    final mac = ref.read(macServerClientProvider);
    final (word, line) = _signText(s);
    final open = s.isUp || s.state == 'starting';
    final board = open ? c.sign : c.closedSign;
    final series = ref.watch(allSeriesProvider.select((l) => l.length));
    final scanned = ref.watch(lastScanProvider).value;
    final more = [
      if (series > 0) '$series series on the shelves.',
      if (scanned != null && s.state == 'running') lastScanLine(context, scanned),
    ].join(' ');
    final narrow = width < 600;

    Widget button(String label, VoidCallback? onPressed, {bool filled = false}) =>
        ShopBareButton(
          label: label,
          onPressed: onPressed,
          height: 30,
          fill: filled ? ShopColors.onSign : Colors.transparent,
          ink: filled ? board : ShopColors.onSign,
          border: ShopColors.onSign,
          borderWidth: 1.5,
          focus: filled ? c.accent : const Color(0xFFFFB800),
        );
    final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
      if (s.state == 'stopped')
        button('Start', s.folders.isEmpty ? null : mac.start, filled: true)
      else ...[
        if (s.isUp) ...[
          button('Restart', mac.restart),
          const SizedBox(width: 8),
        ],
        button('Stop', mac.stop),
      ],
    ]);
    // VoiceOver hears the plain state, as in the menu bar.
    final title = Semantics(
      container: true,
      label: 'Server ${s.state}',
      header: true,
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(word,
            style: const TextStyle(
                fontFamily: 'Sora',
                fontSize: 66,
                fontWeight: FontWeight.w600,
                height: 1,
                letterSpacing: -2,
                color: ShopColors.onSign)),
      ),
    );
    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(line,
            style: const TextStyle(
                fontSize: 15,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: ShopColors.onSign)),
        if (more.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(more,
                style: const TextStyle(
                    fontSize: 13, color: ShopColors.onSignDim)),
          ),
        if (s.state == 'scanning')
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(
              value: s.total > 0 ? s.scanned / s.total : null,
              minHeight: 4,
              color: ShopColors.onSign,
              backgroundColor: ShopColors.onSign.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );

    return Column(children: [
      ExcludeSemantics(
        child: CustomPaint(
            size: Size(width, 34),
            painter: _ChainPainter(c.t2.withValues(alpha: 0.8))),
      ),
      Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
            color: board, borderRadius: BorderRadius.circular(16)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 118),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(
            border: Border.all(color: ShopColors.onSign, width: 2),
            borderRadius: BorderRadius.circular(11),
          ),
          child: narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: 12),
                    lines,
                    const SizedBox(height: 14),
                    buttons,
                  ],
                )
              : Row(children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width * 0.38),
                    child: title,
                  ),
                  const SizedBox(width: 24),
                  Expanded(child: lines),
                  const SizedBox(width: 20),
                  buttons,
                ]),
        ),
      ),
    ]);
  }
}

/// The chain a sign hangs by, from a peg in the middle.
class _ChainPainter extends CustomPainter {
  final Color color;
  const _ChainPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final peg = Offset(size.width / 2, 7);
    final spread = size.width * 0.29;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(
        Path()
          ..moveTo(peg.dx - spread, size.height)
          ..lineTo(peg.dx, peg.dy)
          ..lineTo(peg.dx + spread, size.height),
        line);
    canvas.drawCircle(peg, 5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ChainPainter old) => old.color != color;
}

class _NeedsAttention extends StatelessWidget {
  final List<ServerProblem> problems;
  const _NeedsAttention(this.problems);

  @override
  Widget build(BuildContext context) => ShopCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ShopHeading('Needs attention'),
            const SizedBox(height: 6),
            for (final (i, p) in problems.indexed) ...[
              if (i > 0) const _Rule(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: _ProblemRow(problem: p),
              ),
            ],
          ],
        ),
      );
}

class _Rule extends ConsumerWidget {
  const _Rule();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Divider(
      height: 1, thickness: 1, color: ShopColors.watch(ref, context).hair);
}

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
      Icon(review ? Icons.inbox_outlined : Icons.warning_amber_rounded,
          size: 18,
          color: review
              ? sc.t2
              : sc.dark
                  ? AppTheme.amber
                  : const Color(0xFF8A5A00)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.title,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600, color: sc.tx)),
            if (p.line case final line? when line.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(line, style: TextStyle(fontSize: 12, color: sc.t2)),
              ),
          ],
        ),
      ),
      const SizedBox(width: 12),
      ShopButton(label, onPressed: onPressed),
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
    final c = ShopColors.watch(ref, context);
    final quiet = TextStyle(fontSize: 13, height: 1.4, color: c.t2);
    final address = s.urls.where((u) => !u.contains('//127.0.0.1')).firstOrNull;

    Widget card(String line, [Widget? rest]) => ShopCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ShopHeading('Read on your iPad'),
              const SizedBox(height: 5),
              Text(line, style: quiet),
              if (rest != null) ...[const SizedBox(height: 14), rest],
            ],
          ),
        );
    if (!s.isUp) return card('Start the server to connect a device.');
    if (address == null) {
      return card("This Mac isn't on a network right now. Connect it to Wi-Fi "
          'to read on your devices.');
    }
    if (address != _qrFor) {
      _qrFor = address;
      _qr = ref.read(macServerClientProvider).qrCode(address);
    }

    Widget field(String label, String value, List<Widget> actions) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: c.t2)),
            const SizedBox(height: 1),
            SelectableText(value,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600, color: c.tx)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: actions),
          ],
        );
    ShopButton copy(String v) => ShopButton('Copy',
        onPressed: () => Clipboard.setData(ClipboardData(text: v)));

    return card(
      'In SpinRack on your iPad or iPhone, add a server with this address and '
      'password.',
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FutureBuilder<Uint8List>(
          future: _qr,
          builder: (_, snap) => Container(
            width: 136,
            height: 136,
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(6)),
            child: snap.hasData
                ? Image.memory(snap.data!,
                    filterQuality: FilterQuality.none,
                    gaplessPlayback: true,
                    semanticLabel: 'QR code for the server address')
                : null,
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            field('Address', address, [copy(address)]),
            const SizedBox(height: 10),
            field('Password', _showPassword ? s.password : '••••••', [
              ShopButton(_showPassword ? 'Hide' : 'Show',
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword)),
              copy(s.password),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// How many of [series] are in [folder].
int seriesInFolder(Iterable<Series> series, String folder) => series
    .where((s) => s.folderPath == folder || s.folderPath.startsWith('$folder/'))
    .length;

class _Folders extends ConsumerWidget {
  final List<MacFolder> folders;
  const _Folders({required this.folders});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final running =
        ref.watch(macServerProvider.select((s) => s?.state == 'running'));
    final scan = ref.watch(scanStatusProvider.select((s) => s.phase));
    return ShopCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Expanded(child: ShopHeading('Folders')),
            ShopButton(
              scan == ScanPhase.scanning ? 'Scanning…' : 'Scan Now',
              onPressed: running && scan != ScanPhase.scanning
                  ? () => ref.read(scanStatusProvider.notifier).startScan()
                  : null,
            ),
          ]),
          if (scan == ScanPhase.error)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text("Couldn't scan. Try again.",
                  style: TextStyle(fontSize: 12, color: c.t2)),
            ),
          const SizedBox(height: 8),
          for (final f in folders) ...[
            _FolderRow(folder: f),
            const _Rule(),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ShopButton('Add Folder…',
                onPressed: () => ref.read(macServerClientProvider).addFolder()),
          ),
        ],
      ),
    );
  }
}

class _FolderRow extends ConsumerWidget {
  final MacFolder folder;
  const _FolderRow({required this.folder});

  Future<void> _remove(BuildContext context, MacServer mac) async {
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
    if (yes == true) await mac.removeFolder(folder.path);
  }

  Future<void> _menu(BuildContext context, WidgetRef ref) async {
    final mac = ref.read(macServerClientProvider);
    final box = context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final choice = await showShopMenu(context, at, [
      if (folder.online) const ShopMenuItem('finder', 'Show in Finder'),
      const ShopMenuItem('remove', 'Remove…'),
    ]);
    if (choice == 'finder') await mac.revealInFinder(folder.path);
    if (choice == 'remove' && context.mounted) await _remove(context, mac);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final f = folder;
    // 0 says nothing: a folder reached by another path counts none.
    final n = ref.watch(
        allSeriesProvider.select((all) => seriesInFolder(all, f.path)));
    final state = [
      if (n > 0) '$n series',
      if (f.hasComics == false) 'no comics found',
      if (!f.writable) 'read-only',
      f.online ? 'online' : 'offline',
    ].join(', ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        Icon(f.online ? Icons.folder_outlined : Icons.folder_off_outlined,
            size: 17, color: c.t2),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: f.path,
                waitDuration: const Duration(milliseconds: 700),
                excludeFromSemantics: true,
                child: Text(f.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600, color: c.tx)),
              ),
              Text(state[0].toUpperCase() + state.substring(1),
                  style: TextStyle(fontSize: 12, color: c.t2)),
            ],
          ),
        ),
        Builder(
          builder: (context) => IconButton(
            tooltip: 'Options for ${f.path}',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.more_horiz_rounded, size: 17, color: c.t2),
            onPressed: () => _menu(context, ref),
          ),
        ),
      ]),
    );
  }
}

/// The newest series, on a shelf at the bottom of the page.
class _JustIn extends ConsumerWidget {
  final double width;
  const _JustIn({required this.width});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final series = ref.watch(justInProvider);
    if (series.isEmpty) return const SizedBox.shrink();
    final fit = shelfFit(width - 2 * shelfInset, target: 72, gap: 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        const ShopHeading('Just in'),
        const SizedBox(height: 10),
        Shelf(cover: fit.cover, gap: 14, items: [
          for (final s in series.take(fit.count))
            SeriesOnShelf(
                key: ValueKey('just-in-${s.id}'),
                series: s,
                width: fit.cover,
                labelled: false),
        ]),
      ],
    );
  }
}
