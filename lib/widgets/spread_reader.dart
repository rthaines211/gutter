import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:path/path.dart' as p;

import '../providers/providers.dart';
import 'zoom_wrapper.dart';

/// The Mac's two-page layout: one PageView over spread units (1-2 page
/// indices each, from `pairPages`), each unit fit to the window and
/// pinch-zoomable. Zoom steps, curl and guided view stay in PageReader.
class SpreadReader extends StatefulWidget {
  const SpreadReader({
    super.key,
    required this.controller,
    required this.units,
    required this.pageUrlBuilder,
    this.localPagesPath,
    required this.rtl,
    required this.onPageChanged,
    this.onImageLoaded,
    this.background = Colors.black,
    this.endCardBuilder,
    this.onPageFailed,
  });

  /// A page couldn't be shown (load error, missing local file): the reader
  /// still has to hand over from the cover flight.
  final VoidCallback? onPageFailed;

  /// When non-null, an end card follows the last unit; landing on it reports
  /// the page count, as PageReader's end card does.
  final WidgetBuilder? endCardBuilder;

  /// Indexes units, not pages.
  final PageController controller;
  final List<List<int>> units;
  final String Function(int page) pageUrlBuilder;

  /// If set, pages are read from this local directory instead of the network.
  final String? localPagesPath;

  /// The PageView runs right to left and a unit's lower page is on the right.
  final bool rtl;

  /// The page to report for the unit now shown: its first page, except the
  /// last unit, which reports its last page (so finishing reads as finished).
  final ValueChanged<int> onPageChanged;
  final void Function(int page, int width, int height)? onImageLoaded;
  final Color background;

  @override
  State<SpreadReader> createState() => _SpreadReaderState();
}

class _SpreadReaderState extends State<SpreadReader> {
  /// Size listeners still waiting for their first frame.
  final Map<int, (ImageStream, ImageStreamListener)> _listeners = {};

  /// Pages whose size was asked for (once each).
  final Set<int> _sized = {};

  /// Local page files by name ('001' → 001.jpg), listed once per directory.
  (String, Map<String, File>)? _localFiles;

  @override
  void dispose() {
    for (final (stream, listener) in _listeners.values) {
      stream.removeListener(listener);
    }
    super.dispose();
  }

  ImageProvider? _provider(int page) {
    final dir = widget.localPagesPath;
    if (dir == null) {
      final url = widget.pageUrlBuilder(page);
      return CachedNetworkImageProvider(url,
          headers: imageHeadersOf(context, url));
    }
    if (_localFiles?.$1 != dir) {
      Map<String, File> files;
      try {
        files = {
          for (final f in Directory(dir).listSync().whereType<File>())
            p.basenameWithoutExtension(f.path): f,
        };
      } catch (_) {
        files = {};
      }
      _localFiles = (dir, files);
    }
    final f = _localFiles!.$2[(page + 1).toString().padLeft(3, '0')];
    return f == null ? null : FileImage(f);
  }

  Widget _page(int page, Alignment alignment) {
    final provider = _provider(page);
    if (provider == null) return _broken();
    if (widget.onImageLoaded != null && _sized.add(page)) {
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      // One size is enough; a held listener keeps the decoded page alive
      // outside the image cache's limit. Removed here, not in dispose: an
      // evicted completer throws on a second removeListener.
      void done() {
        _listeners.remove(page);
        stream.removeListener(listener);
      }
      listener = ImageStreamListener((info, _) {
        done();
        final w = info.image.width, h = info.image.height;
        info.dispose(); // the listener's own clone
        // Can arrive synchronously (cached) while building.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onImageLoaded!(page, w, h);
        });
      }, onError: (_, _) => done());
      // Before addListener: a cached hit calls back inside it.
      _listeners[page] = (stream, listener);
      stream.addListener(listener);
    }
    return Image(
      image: provider,
      fit: BoxFit.contain,
      alignment: alignment,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, _, _) => _broken(),
    );
  }

  Widget _broken() {
    widget.onPageFailed?.call(); // CoverReveal.ready() is safe during build
    return const Center(
        child: Icon(Icons.broken_image, size: 64, color: Colors.grey));
  }

  @override
  Widget build(BuildContext context) {
    final units = widget.units;
    return ColoredBox(
      color: widget.background,
      child: PageView.builder(
        controller: widget.controller,
        reverse: widget.rtl,
        itemCount: units.length + (widget.endCardBuilder != null ? 1 : 0),
        onPageChanged: (i) => widget.onPageChanged(i >= units.length
            ? units.last.last + 1
            : i == units.length - 1
                ? units[i].last
                : units[i].first),
        itemBuilder: (context, i) {
          if (i >= units.length) return widget.endCardBuilder!(context);
          final unit = units[i];
          // Left to right on screen: in RTL the lower page goes on the right.
          final shown = widget.rtl ? unit.reversed.toList() : unit;
          return ZoomWrapper(
            key: ValueKey(unit.join(',')),
            child: Row(
              children: [
                for (var j = 0; j < shown.length; j++)
                  Expanded(
                    child: _page(
                      shown[j],
                      // The two pages meet at the gutter.
                      shown.length == 1
                          ? Alignment.center
                          : j == 0
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
