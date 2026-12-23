import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../config/platform.dart';
import '../models/free_shelf.dart';
import '../services/local_import.dart';
import 'cache_providers.dart';
import 'download_provider.dart';
import 'free_shelf_provider.dart';
import 'mirror_provider.dart';
import 'navigation_provider.dart';
import 'server_actions.dart';
import 'source_provider.dart';

/// Lets the person pick comic files (the system Files picker, see
/// `ComicPicker` in AppDelegate.swift and ComicPicker.kt). Returns the paths of *copies* in the
/// app's temp directory, empty when they cancel; the import deletes each
/// copy when it is done with it.
final comicFilePickerProvider = Provider<Future<List<String>> Function()>(
    (ref) => () async => isMac
        ? const <String>[]
        : await const MethodChannel('app.comic_reader/files')
            .invokeListMethod<String>('pickComics') ??
        const []);

/// Pepper&Carrot #1 by David Revoy (CC BY 4.0), for a first read with no
/// server and no files. Show [sampleComicCredit] wherever it is offered.
const sampleComicAsset = 'assets/sample/pepper_carrot_001.cbz';
const sampleComicCredit =
    'Pepper&Carrot by David Revoy, CC BY 4.0, www.peppercarrot.com';

/// The most a free shelf download may be: these books run 30 to 60 MB, so
/// anything far past that is not a comic.
const maxFreeDownloadBytes = 500 * 1024 * 1024;

class FreeShelfDownloadException implements Exception {
  final String message;
  const FreeShelfDownloadException(this.message);
  @override
  String toString() => 'FreeShelfDownloadException($message)';
}

/// One picked file: [problem] is null when it was imported.
typedef ImportOutcome = ({String fileName, String? problem});

String importProblem(LocalImportError e) => switch (e) {
      LocalImportError.notAZip => 'Not a CBZ file.',
      LocalImportError.noImages => 'No pages found in it.',
      LocalImportError.alreadyImported => 'Already imported.',
      LocalImportError.tooLarge => 'Too large (over 4 GB unpacked).',
    };

/// How far a running import is, or null when none runs.
final localImportProvider =
    NotifierProvider<LocalImportNotifier, ({int done, int total})?>(
        LocalImportNotifier.new);

class LocalImportNotifier extends Notifier<({int done, int total})?> {
  @override
  ({int done, int total})? build() => null;

  /// Picks files and imports them into the active (local) source, one by
  /// one, then lists them in Downloads and syncs so the Library shows them.
  /// [intoLocal] is the one-step path from onboarding and Servers: the local
  /// source becomes active (made if there is none) and the Library opens,
  /// but only once a file is picked, so a cancel changes nothing.
  /// Free: no Pro gate, never [DownloadManager.enqueue].
  Future<List<ImportOutcome>> pickAndImport({bool intoLocal = false}) async {
    if (state != null) return const [];
    return _import(await ref.read(comicFilePickerProvider)(), intoLocal);
  }

  /// The bundled sample ([sampleComicAsset]), imported like a picked file
  /// through the same one-step path, so the Library opens on it. Already
  /// imported: the import says so and the Library still opens.
  Future<List<ImportOutcome>> importSample() async {
    if (state != null) return const [];
    final data = await rootBundle.load(sampleComicAsset);
    // The temp copy's name is what the import parses: Pepper&Carrot, #1.
    final path = p.join(Directory.systemTemp.path, 'Pepper&Carrot 001.cbz');
    await File(path).writeAsBytes(data.buffer.asUint8List(), flush: true);
    return _import([path], true);
  }

  /// A free shelf book: downloads its CBZ to a temp file, then imports it
  /// like the sample (one step into the local source, the Library opens),
  /// with the book's publisher and scan credits kept in its metadata.
  /// Already on the device: the import says so and the Library still opens.
  /// Throws [FreeShelfDownloadException] when the download fails.
  Future<List<ImportOutcome>> importFree(FreeBook book) async {
    if (state != null || !book.available) return const [];
    state = (done: 0, total: 1);
    final Directory dir;
    try {
      dir = await Directory.systemTemp.createTemp('free_shelf');
    } catch (e) {
      state = null;
      throw FreeShelfDownloadException(e.toString());
    }
    final path = p.join(dir.path, book.fileName);
    try {
      await _download(Uri.parse(book.download), File(path));
    } catch (e) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
      throw FreeShelfDownloadException(e.toString());
    } finally {
      state = null;
    }
    try {
      return await _import([path], true, extra: book.importMetadata);
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _download(Uri url, File to) async {
    final res = await ref
        .read(freeShelfHttpProvider)
        .send(http.Request('GET', url))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    final sink = to.openWrite();
    var size = 0;
    try {
      await for (final chunk
          in res.stream.timeout(const Duration(seconds: 30))) {
        size += chunk.length;
        if (size > maxFreeDownloadBytes) {
          throw HttpException('Download over the size limit', uri: url);
        }
        sink.add(chunk);
      }
    } finally {
      await sink.close();
    }
  }

  Future<List<ImportOutcome>> _import(List<String> paths, bool intoLocal,
      {Map<String, dynamic>? extra}) async {
    if (paths.isEmpty) return const [];
    if (intoLocal) {
      ref.read(navigationProvider.notifier).go(NavDestination.library);
      ref.read(serverActionsProvider).useLocal();
    }
    final sourceId = ref.read(activeSourceProvider).id;
    final outcomes = <ImportOutcome>[];
    state = (done: 0, total: paths.length);
    try {
      final docsDir = await ref.read(docsDirProvider.future);
      for (final path in paths) {
        String? problem;
        try {
          final comic = await importCbz(
              cbzPath: path,
              docsDir: docsDir,
              sourceId: sourceId,
              extra: extra);
          await ref.read(downloadManagerProvider)?.adopt(comic.comicId, sourceId);
        } on LocalImportException catch (e) {
          problem = importProblem(e.error);
        } catch (_) {
          problem = 'Could not be imported.';
        } finally {
          // The picker's copy: don't keep the comic twice.
          try {
            await File(path).delete();
          } catch (_) {}
        }
        outcomes.add((fileName: p.basename(path), problem: problem));
        state = (done: outcomes.length, total: paths.length);
      }
      try {
        // ponytail: right after a source switch the engine can still be
        // null; wait up to 2 s for it, else the next timed sync lists them.
        for (var i = 0; i < 20 && ref.read(syncEngineProvider) == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await ref.read(syncEngineProvider)?.sync(force: true);
      } catch (_) {
        // The next sync (launch, resume, the 60 s timer) lists them.
      }
    } finally {
      state = null;
    }
    return outcomes;
  }
}
