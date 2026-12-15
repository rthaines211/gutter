import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/comic_style.dart';
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../providers/accent_provider.dart';
import '../providers/mac_server_provider.dart';
import '../services/mac_server.dart';
import '../widgets/spinrack_mark.dart';

enum MacFirstRunStep { folders, scan, ipad, metadata }

/// The Mac's first launch: comics folders, the first scan, pairing an iPad
/// and an optional ComicVine key.
class MacFirstRunScreen extends ConsumerStatefulWidget {
  const MacFirstRunScreen({super.key});

  @override
  ConsumerState<MacFirstRunScreen> createState() => _MacFirstRunScreenState();
}

class _MacFirstRunScreenState extends ConsumerState<MacFirstRunScreen> {
  var _step = MacFirstRunStep.folders;

  void _next() => setState(
      () => _step = MacFirstRunStep.values[_step.index + 1]);

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final body = switch (_step) {
      MacFirstRunStep.folders => _FoldersStep(accent: accent, onContinue: _next),
      _ => const SizedBox.shrink(),
    };
    return Scaffold(
      backgroundColor: context.scheme.bg,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  SpinRackMark(
                    size: 28,
                    accent: accent,
                    background: const Color(0xFF1B1720),
                    radius: 7,
                  ),
                  const SizedBox(width: 10),
                  Text(wordmarkText,
                      style: AppTheme.wordmarkStyle(
                        ComicTokens.watch(ref, context, accent),
                        fontSize: 18,
                      ).copyWith(color: context.scheme.tx)),
                ]),
                const SizedBox(height: 28),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Step title and line, shared by every step.
class FirstRunHeading extends StatelessWidget {
  final String title, line;
  const FirstRunHeading(this.title, this.line, {super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w700, color: context.scheme.tx)),
          const SizedBox(height: 8),
          Text(line, style: TextStyle(fontSize: 14, color: context.scheme.t2)),
          const SizedBox(height: 20),
        ],
      );
}

class _FoldersStep extends ConsumerWidget {
  final Color accent;
  final VoidCallback onContinue;
  const _FoldersStep({required this.accent, required this.onContinue});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(macServerProvider)?.folders ?? const <MacFolder>[];
    final server = ref.read(macServerClientProvider);
    final ready = folders.any((f) => f.hasComics == true);
    final allChecked = folders.every((f) => f.hasComics != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FirstRunHeading(
          'Choose your comics folders',
          'Add each folder or network share that holds comics. SpinRack finds '
              'comics in folders at any depth.',
        ),
        OutlinedButton.icon(
          onPressed: () => server.addFolder(),
          icon: const Icon(Icons.create_new_folder_outlined, size: 16),
          label: const Text('Add Folder…'),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: ListView(children: [
            for (final f in folders)
              _FolderRow(folder: f, onRemove: () => server.removeFolder(f.path)),
          ]),
        ),
        if (folders.isNotEmpty && !ready && allChecked)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'None of these folders has comics yet. Add another folder to continue.',
              style: TextStyle(fontSize: 13, color: context.scheme.t2),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent),
            onPressed: ready ? onContinue : null,
            child: const Text('Continue'),
          ),
        ),
      ],
    );
  }
}

class _FolderRow extends StatelessWidget {
  final MacFolder folder;
  final VoidCallback onRemove;
  const _FolderRow({required this.folder, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final s = context.scheme;
    final name = folder.path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? folder.path;
    Widget pill(String text) => Container(
          margin: const EdgeInsets.only(left: 8),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: s.s2,
            borderRadius: BorderRadius.circular(AppTheme.r4),
          ),
          child: Text(text, style: TextStyle(fontSize: 11, color: s.t2)),
        );
    final status = !folder.online
        ? 'Not connected'
        : folder.hasComics == null
            ? 'Checking…'
            : null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: s.s1,
        borderRadius: BorderRadius.circular(AppTheme.r12),
        border: Border.all(color: s.borderFaint, width: 0.5),
      ),
      child: Row(children: [
        Icon(Icons.folder_outlined, size: 20, color: s.t2),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text(name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700, color: s.tx)),
                ),
                if (!folder.writable) pill('read-only'),
                if (status != null) pill(status),
              ]),
              const SizedBox(height: 2),
              Text(folder.path,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: s.t3)),
              if (folder.hasComics == false)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(children: [
                    Icon(Icons.warning_amber_rounded, size: 14, color: s.t2),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text('No comics found in this folder or its subfolders',
                          style: TextStyle(fontSize: 12, color: s.t2)),
                    ),
                  ]),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Remove',
          icon: Icon(Icons.close, size: 16, color: s.t3),
          onPressed: onRemove,
        ),
      ]),
    );
  }
}
