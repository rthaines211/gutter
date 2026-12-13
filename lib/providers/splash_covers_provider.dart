import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'cache_providers.dart';
import 'mirror_provider.dart';
import 'source_provider.dart';

/// Most covers the start-up rack holds: ten slots on each of three shelves.
const splashCoverCount = 30;

/// Width covers are decoded at for the rack. The front comic is about 67pt
/// wide on the 400pt iPad mark, so this stays sharp at 3x with room to spare.
const splashCoverDecodeWidth = 200;

/// The covers the start-up rack ([SpinRackSplash]) shows, most relevant first:
/// series being read, then series read before, then the newest added.
///
/// Only covers already saved on the device (`<docs>/covers/<sourceId>/`), so
/// launch never waits on the server or the network. Empty when there are none
/// yet (first launch, no server, nothing synced) or anything fails: the rack
/// then shows its drawn comics. Auto-disposed, freeing the decoded images,
/// once the splash is gone.
final splashCoversProvider =
    FutureProvider.autoDispose<List<ui.Image>>((ref) async {
  try {
    final docsDir = await ref.watch(docsDirProvider.future);
    final source = ref.read(activeSourceProvider);
    if (source.baseUrl.isEmpty) return const [];
    final ids = await ref.read(mirrorDbProvider).recentSeriesIds();
    final dir = p.join(docsDir, 'covers', source.id);
    final paths = <String>[];
    for (final id in ids) {
      final path = p.join(dir, '$id.jpg');
      if (await File(path).exists()) paths.add(path);
      if (paths.length == splashCoverCount) break;
    }
    final decoded = await Future.wait(paths.map(_decode));
    final images = [for (final i in decoded) ?i];
    if (!ref.mounted) {
      for (final i in images) {
        i.dispose();
      }
      return const [];
    }
    ref.onDispose(() {
      for (final i in images) {
        i.dispose();
      }
    });
    return images;
  } catch (_) {
    return const [];
  }
});

Future<ui.Image?> _decode(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes,
        targetWidth: splashCoverDecodeWidth, allowUpscaling: false);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    return null; // a half-written or unreadable file: leave its slot drawn
  }
}
