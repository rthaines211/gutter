import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import '../providers/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:path/path.dart' as p;
import 'zoom_wrapper.dart';
import '../services/page_prefetcher.dart';
import '../services/zoom_math.dart';
import '../services/curl_geometry.dart';
import 'page_curl_painter.dart';

/// Back of a curling sheet. ponytail: one warm white; tune on device.
const _paper = Color(0xFFF6F1E7);

/// One page curl in flight. Owns its images and shader.
class _Curl {
  _Curl(this.from, this.to, this.direction, this.dy);
  final int from, to;
  final CurlDirection direction;
  double dy;
  double dragDx = 0;
  bool ready = false;

  ui.Image? sheet; // the page being turned
  ui.Image? cover; // back turns: the current view, shown while [to] renders
  ui.FragmentShader? shader; // null: the sheet slides flat (no shader)
  bool get rendering => cover != null;

  bool get forward => direction == CurlDirection.forward;

  void dispose() {
    sheet?.dispose();
    cover?.dispose();
    shader?.dispose();
    sheet = cover = shader = null;
  }
}

class PageReader extends StatefulWidget {
  final PageController controller;
  final int pageCount;
  final String Function(int page) pageUrlBuilder;
  final bool rtl;
  final ValueChanged<int> onPageChanged;
  final PagePrefetcher? prefetcher;
  final void Function(int page, int width, int height)? onImageLoaded;

  /// The image provider used for each page, reported once per page. Bubble zoom
  /// resolves it again (an image-cache hit) to cut balloons out of the page.
  final void Function(int page, ImageProvider provider)? onPageProvider;
  final TransformationController? transformationController;
  final bool isZoomed;
  final ValueChanged<bool>? onZoomChanged;

  /// Set of page indices whose transforms are ready (no flash on display).
  final Set<int> readyPages;

  /// Page turn animation mode: 'slide' (default), 'fade', 'none' or 'curl'.
  final String pageAnimation;

  /// Fires once each time a curl turns the page (not on a spring-back).
  final VoidCallback? onCurlTurned;

  /// Set true while a curl runs (prep included), false after. Owned by the
  /// caller, which hides what it floats over the page (panel pop-outs).
  final ValueNotifier<bool>? curling;

  /// Painted behind the pages, so curl snapshots are opaque. Match the
  /// reader's background.
  final Color background;

  /// When non-null, an extra virtual page is appended at index pageCount.
  /// Used to render an end-of-issue card. The builder is responsible for
  /// the page's full content — no transforms, no prefetch, no image lifecycle.
  final WidgetBuilder? endCardBuilder;

  /// Called when the InteractiveViewer transform ends (for zoom lock wiring).
  final ValueChanged<Matrix4>? onTransformEnd;

  /// If set, pages are read from this local directory instead of network URLs.
  final String? localPagesPath;

  /// Fires when a page receives an overscroll gesture (drag past edge).
  /// Reader maps this to PanSequenceController advance/retreat.
  final ValueChanged<EdgeDirection>? onOverscroll;

  /// Passed to each page's [ZoomWrapper.allowPan].
  final bool Function()? allowPan;

  /// Computes the display rect for the page at [index] given the current
  /// viewport. Returns null if the page's image dimensions aren't loaded yet.
  /// Used by ZoomWrapper for overscroll detection (no-ops when null).
  final Rect? Function(int index, Size viewport)? displayRectForPage;

  /// Transform the reader will apply to [index] once it becomes current.
  /// Used to draw the incoming fade overlay at its real framing instead of
  /// borrowing the outgoing page's zoom. Null → identity.
  final Matrix4? Function(int index, Size viewport)? landingTransformFor;

  const PageReader({
    super.key,
    required this.controller,
    required this.pageCount,
    required this.pageUrlBuilder,
    required this.rtl,
    required this.onPageChanged,
    this.prefetcher,
    this.onImageLoaded,
    this.onPageProvider,
    this.transformationController,
    this.isZoomed = false,
    this.onZoomChanged,
    this.readyPages = const {},
    this.pageAnimation = 'slide',
    this.onCurlTurned,
    this.curling,
    this.background = Colors.black,
    this.endCardBuilder,
    this.onTransformEnd,
    this.localPagesPath,
    this.onOverscroll,
    this.allowPan,
    this.displayRectForPage,
    this.landingTransformFor,
  });

  @override
  State<PageReader> createState() => PageReaderState();
}

class PageReaderState extends State<PageReader>
    with TickerProviderStateMixin {
  AnimationController? _fadeController;
  int _fadingFromPage = 0;
  int _fadingToPage = 0;
  Matrix4 _fadeFromTransform = Matrix4.identity();
  bool _isFading = false;
  bool get isFading => _isFading;

  AnimationController? _curlController; // value = curl progress, 0 flat, 1 gone
  _Curl? _curl;
  bool _busy = false; // from the first request to the end, prep included
  bool get isCurling => _busy;
  bool get _curlBusy => _busy;
  set _curlBusy(bool v) {
    _busy = v;
    final n = widget.curling;
    if (n == null || n.value == v) return;
    // Mid-build (a drop from didUpdateWidget, say) a listener elsewhere in
    // the tree can't be marked dirty: tell it after the frame.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) n.value = _busy;
      });
    } else {
      n.value = v;
    }
  }
  // endCurl called before the overlay was ready: applied once it is.
  double? _pendingVelocity;
  Completer<bool>? _pendingEnd;
  Size? _curlScreen;
  final _viewKey = GlobalKey(); // RepaintBoundary round the PageView
  final _sheetKey = GlobalKey(); // back turns: the target page, offscreen

  final Map<int, ({ImageStream stream, ImageStreamListener listener})>
  _imageListeners = {};
  Map<String, List<File>>? _localFileCache;

  @override
  void initState() {
    super.initState();
    _initFadeController();
  }

  @override
  void didUpdateWidget(PageReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageAnimation != widget.pageAnimation) {
      _dropCurl();
      _disposeFadeController();
      _initFadeController();
    }
    if (oldWidget.localPagesPath != widget.localPagesPath) {
      _localFileCache = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.sizeOf(context);
    if (_curlBusy && screen != _curlScreen) _dropCurl();
  }

  @override
  void dispose() {
    _dropCurl();
    _disposeFadeController();
    for (final entry in _imageListeners.values) {
      entry.stream.removeListener(entry.listener);
    }
    _imageListeners.clear();
    super.dispose();
  }

  void _initFadeController() {
    if (widget.pageAnimation == 'fade') {
      _fadeController = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 300),
      );
    }
    if (widget.pageAnimation == 'curl') {
      _curlController = AnimationController(vsync: this);
    }
  }

  void _disposeFadeController() {
    _fadeController?.dispose();
    _fadeController = null;
    _curlController?.dispose();
    _curlController = null;
  }

  int get _currentPage =>
      widget.controller.page?.round() ?? widget.controller.initialPage;

  int get _lastIndex =>
      widget.endCardBuilder != null ? widget.pageCount : widget.pageCount - 1;

  /// Curl to [page] (420 ms). Without a snapshot, or back to a page not
  /// yet shown, it slides instead. True when the page turned (curl or
  /// slide); false when a curl was already running, or it was cancelled.
  Future<bool> curlToPage(int page) async {
    if (_curlBusy || _curlController == null) return false;
    final from = _currentPage;
    if (page == from || page < 0 || page > _lastIndex) return false;
    final dir = page > from ? CurlDirection.forward : CurlDirection.back;
    final ready = await _prepareCurl(from, page, dir, 0);
    if (ready == false) {
      if (!mounted) return false;
      await widget.controller.animateToPage(page,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOutCubic);
      return true;
    }
    if (ready == null) return false;
    if (!await _animateCurl(dir == CurlDirection.forward ? 1 : 0)) return false;
    _finishCurl(turned: true);
    return true;
  }

  /// Start a finger-driven curl. [dy] is the finger's offset from the page's
  /// vertical centre.
  void beginCurl(CurlDirection d, {required double dy}) {
    if (_curlBusy || _curlController == null) return;
    final from = _currentPage;
    final to = from + (d == CurlDirection.forward ? 1 : -1);
    if (to < 0 || to > _lastIndex) return;
    _prepareCurl(from, to, d, dy).then((ready) {
      final c = _curl;
      if (ready != true || c == null) {
        // ponytail: no snapshot → no interactive turn; the gesture is lost.
        _completePendingEnd(false);
        return;
      }
      c.ready = true;
      _applyDrag(c);
      final v = _pendingVelocity;
      final done = _pendingEnd;
      _pendingVelocity = null;
      _pendingEnd = null;
      if (v != null) endCurl(v).then(done!.complete);
    });
  }

  /// [dragDx]: the finger's horizontal travel since [beginCurl].
  void updateCurl(double dragDx, {required double dy}) {
    final c = _curl;
    if (c == null) return;
    c.dragDx = dragDx;
    c.dy = dy;
    if (c.ready) _applyDrag(c);
  }

  /// Finish a finger-driven curl: turn, or spring back with no page change.
  /// True only when the page turned; false on a spring-back or cancel.
  /// Called before the overlay is ready, it completes once that end has
  /// run. A caller that set a landing flag for the turn (ReaderScreen's
  /// `_landAtEnd`) clears it on false.
  Future<bool> endCurl(double velocityPxPerS) async {
    final c = _curl;
    if (c == null) return false;
    if (!c.ready) {
      _pendingVelocity = velocityPxPerS;
      return (_pendingEnd ??= Completer<bool>()).future;
    }
    final geo = _dragGeometry(c);
    final v = _curlController!.value;
    final turn = geo.shouldComplete(c.forward ? v : 1 - v, velocityPxPerS);
    final end = c.forward == turn ? 1.0 : 0.0;
    if (!await _animateCurl(end)) return false;
    _finishCurl(turned: turn);
    return turn;
  }

  /// Drop the curl at once; the page does not change.
  void cancelCurl() {
    if (!_curlBusy) return;
    _dropCurl();
    if (mounted) setState(() {});
  }

  /// [cancelCurl] without the rebuild, for lifecycle hooks a build follows.
  void _completePendingEnd(bool turned) {
    final done = _pendingEnd;
    _pendingEnd = null;
    _pendingVelocity = null;
    if (done != null && !done.isCompleted) done.complete(turned);
  }

  void _dropCurl() {
    _completePendingEnd(false);
    _curlController?.stop();
    _curl?.dispose();
    _curl = null;
    _curlBusy = false;
  }

  CurlGeometry _dragGeometry(_Curl c) => CurlGeometry(
        size: context.size ?? MediaQuery.sizeOf(context),
        rtl: widget.rtl,
        direction: c.direction,
      );

  void _applyDrag(_Curl c) {
    final p = _dragGeometry(c).progressForDrag(c.dragDx);
    _curlController!.value = c.forward ? p : 1 - p;
    setState(() {}); // dy lives outside the controller
  }

  Future<ui.Image?> _snapshot(GlobalKey key) async {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) return null;
    try {
      return await box.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    } catch (_) {
      return null; // e.g. not painted yet
    }
  }

  /// Snapshot the sheet and show the overlay at the turn's start.
  /// true = ready; false = no snapshot (caller may slide); null = cancelled.
  Future<bool?> _prepareCurl(
      int from, int to, CurlDirection dir, double dy) async {
    // A back sheet is a picture of [to]; one never shown is still at
    // opacity 0 (or loading), so it would curl in blank. Slide instead.
    final endCard = widget.endCardBuilder != null && to == widget.pageCount;
    if (dir == CurlDirection.back && !endCard && !widget.readyPages.contains(to)) {
      return false;
    }
    _curlBusy = true;
    _curlScreen = MediaQuery.sizeOf(context);
    final c = _curl = _Curl(from, to, dir, dy);
    bool live() => mounted && identical(_curl, c);

    final program = await PageCurlShader.load();
    final shot = live() ? await _snapshot(_viewKey) : null;
    if (!live()) {
      shot?.dispose();
      return null;
    }
    if (shot == null) {
      _curl = null;
      _curlBusy = false;
      return false;
    }
    c.shader = program?.fragmentShader();
    if (c.forward) {
      c.sheet = shot;
    } else {
      // The sheet is the previous page at its landing step: draw it under a
      // picture of the current view for one frame, then take its picture.
      setState(() => c.cover = shot);
      await SchedulerBinding.instance.endOfFrame;
      final sheet = live() ? await _snapshot(_sheetKey) : null;
      if (!live()) {
        sheet?.dispose();
        return null;
      }
      if (sheet == null) {
        _curl = null;
        _curlBusy = false;
        c.dispose();
        setState(() {});
        return false;
      }
      c.cover!.dispose();
      c.cover = null;
      c.sheet = sheet;
    }
    _curlController!.value = c.forward ? 0 : 1;
    setState(() {});
    return true;
  }

  /// Animate the curl to [target]; false if cancelled on the way.
  Future<bool> _animateCurl(double target) async {
    final c = _curl;
    final ctrl = _curlController!;
    final ms = (420 * (target - ctrl.value).abs()).round();
    try {
      await ctrl
          .animateTo(target,
              duration: Duration(milliseconds: ms), curve: Curves.easeInOut)
          .orCancel;
    } on TickerCanceled {
      return false;
    }
    return mounted && identical(_curl, c);
  }

  void _finishCurl({required bool turned}) {
    final c = _curl!;
    _curl = null;
    if (turned) {
      widget.controller.jumpToPage(c.to); // its onPageChanged is ignored
      _curlBusy = false;
      widget.onPageChanged(c.to);
      if (widget.endCardBuilder == null || c.to != widget.pageCount) {
        widget.prefetcher?.onPageChanged(
          currentPage: c.to,
          rtl: widget.rtl,
          context: context,
        );
      }
      widget.onCurlTurned?.call();
    }
    _curlBusy = false;
    setState(() {});
    c.dispose(); // the rebuild drops the overlay before the next paint
  }

  /// Trigger a crossfade to [page]. Called by the parent via a GlobalKey.
  void fadeToPage(int page) {
    if (_fadeController == null) return;
    final currentPage =
        widget.controller.page?.round() ?? widget.controller.initialPage;
    setState(() {
      _fadingFromPage = currentPage;
      _fadingToPage = page;
      _fadeFromTransform =
          widget.transformationController?.value.clone() ?? Matrix4.identity();
      _isFading = true;
    });
    _fadeController!.forward(from: 0).then((_) {
      widget.controller.jumpToPage(page);
      widget.onPageChanged(page);
      widget.prefetcher?.onPageChanged(
        currentPage: page,
        rtl: widget.rtl,
        context: context,
      );
      if (mounted) {
        setState(() {
          _isFading = false;
        });
      }
    });
  }

  ScrollPhysics _physics() {
    if (widget.isZoomed ||
        widget.pageAnimation == 'none' ||
        widget.pageAnimation == 'curl') {
      return const NeverScrollableScrollPhysics();
    }
    return const PageScrollPhysics();
  }

  Widget _buildLocalPage(int index) {
    final prefix = (index + 1).toString().padLeft(3, '0');

    // Cache the directory listing to avoid sync I/O on every build
    _localFileCache ??= {};
    final dirPath = widget.localPagesPath!;
    final files = _localFileCache!.putIfAbsent(dirPath, () {
      final dir = Directory(dirPath);
      try {
        return dir.listSync().whereType<File>().toList();
      } catch (_) {
        return [];
      }
    });

    final pageFile = files
        .where((f) => p.basenameWithoutExtension(f.path) == prefix)
        .firstOrNull;

    if (pageFile == null) {
      return const Center(
        child: Icon(Icons.broken_image, size: 64, color: Colors.grey),
      );
    }

    final imageProvider = FileImage(pageFile);

    // Resolve dimensions — manage listener lifecycle
    if (widget.onImageLoaded != null && !_imageListeners.containsKey(index)) {
      widget.onPageProvider?.call(index, imageProvider);
      final listener = ImageStreamListener((info, _) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          widget.onImageLoaded!(index, info.image.width, info.image.height);
        });
      });
      final stream = imageProvider.resolve(const ImageConfiguration());
      _imageListeners[index] = (stream: stream, listener: listener);
      stream.addListener(listener);
    }

    final ready = widget.readyPages.contains(index);
    return Opacity(
      opacity: ready ? 1.0 : 0.0,
      child: Image(
        image: imageProvider,
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
      ),
    );
  }

  /// The page image alone (network or local), filtered, no zoom wrapper.
  Widget _buildPageImage(int index) {
    return widget.localPagesPath != null
        ? _buildLocalPage(index)
        : CachedNetworkImage(
            imageUrl: widget.pageUrlBuilder(index),
            httpHeaders: imageHeadersOf(context, widget.pageUrlBuilder(index)),
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            imageBuilder: (context, imageProvider) {
              if (widget.onImageLoaded != null &&
                  !_imageListeners.containsKey(index)) {
                widget.onPageProvider?.call(index, imageProvider);
                final listener = ImageStreamListener((info, _) {
                  SchedulerBinding.instance.addPostFrameCallback((_) {
                    widget.onImageLoaded!(
                      index,
                      info.image.width,
                      info.image.height,
                    );
                  });
                });
                final stream = imageProvider.resolve(
                  const ImageConfiguration(),
                );
                _imageListeners[index] = (stream: stream, listener: listener);
                stream.addListener(listener);
              }
              // Hide image until transform is ready to prevent flash
              final ready = widget.readyPages.contains(index);
              return Opacity(
                opacity: ready ? 1.0 : 0.0,
                child: Image(
                  image: imageProvider,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                ),
              );
            },
            placeholder: (context, url) =>
                const Center(child: CircularProgressIndicator()),
            errorWidget: (context, url, error) => const Center(
              child: Icon(Icons.broken_image, size: 64, color: Colors.grey),
            ),
          );
  }

  Widget _buildPage(int index) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final displayRect = widget.displayRectForPage?.call(index, viewport);
        return ZoomWrapper(
          externalController: widget.transformationController,
          onZoomChanged: widget.onZoomChanged,
          onTransformEnd: widget.onTransformEnd,
          displayRect: displayRect,
          viewportSize: viewport,
          onOverscroll: widget.onOverscroll,
          allowPan: widget.allowPan,
          child: _buildPageImage(index),
        );
      },
    );
  }

  /// A non-interactive copy of [index] for the fade, drawn at a fixed
  /// transform the same way InteractiveViewer would (origin top-left).
  Widget _buildFadeOverlay(
    int index,
    Key? key,
    Matrix4 Function(Size viewport) transform,
  ) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = Size(constraints.maxWidth, constraints.maxHeight);
          return Transform(
            key: key,
            transform: transform(viewport),
            child: _buildPageImage(index),
          );
        },
      ),
    );
  }

  Widget _buildPageView() {
    final hasEndCard = widget.endCardBuilder != null;
    final effectiveCount = hasEndCard ? widget.pageCount + 1 : widget.pageCount;
    return PageView.builder(
      controller: widget.controller,
      reverse: widget.rtl,
      physics: _physics(),
      onPageChanged: (index) {
        if (_isFading || _curlBusy) return; // avoid double-fire
        widget.onPageChanged(index);
        // Skip prefetch for the virtual end-card index.
        if (hasEndCard && index == widget.pageCount) return;
        widget.prefetcher?.onPageChanged(
          currentPage: index,
          rtl: widget.rtl,
          context: context,
        );
      },
      itemCount: effectiveCount,
      itemBuilder: (context, index) {
        if (hasEndCard && index == widget.pageCount) {
          return widget.endCardBuilder!(context);
        }
        return _buildPage(index);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pageAnimation == 'none') {
      return GestureDetector(
        onHorizontalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity.abs() < 200) return;
          final current =
              widget.controller.page?.round() ?? widget.controller.initialPage;
          // Positive velocity = swipe right (go to previous in LTR, next in RTL)
          final goBack = widget.rtl ? velocity < 0 : velocity > 0;
          if (goBack && current > 0) {
            final target = current - 1;
            widget.controller.jumpToPage(target);
            widget.onPageChanged(target);
            widget.prefetcher?.onPageChanged(
              currentPage: target,
              rtl: widget.rtl,
              context: context,
            );
          } else if (!goBack &&
              current <
                  (widget.endCardBuilder != null
                      ? widget.pageCount
                      : widget.pageCount - 1)) {
            final target = current + 1;
            widget.controller.jumpToPage(target);
            widget.onPageChanged(target);
            // Skip prefetch for the end-card index.
            if (widget.endCardBuilder == null || target != widget.pageCount) {
              widget.prefetcher?.onPageChanged(
                currentPage: target,
                rtl: widget.rtl,
                context: context,
              );
            }
          }
        },
        child: _buildPageView(),
      );
    }

    // The PageView is always child 0 of this Stack. Toggling between a bare
    // PageView and a Stack-wrapped one gave it a new element, which recreated
    // its scroll position at initialPage after every fade — the controller
    // snapped back, the provider→controller sync saw a mismatch and started
    // another fade, forever. A stable tree shape keeps one position alive.
    final fading =
        widget.pageAnimation == 'fade' && _isFading && _fadeController != null;
    final curl = _curl;
    return Stack(
      children: [
        RepaintBoundary(
          key: _viewKey,
          child: ColoredBox(color: widget.background, child: _buildPageView()),
        ),
        if (fading) ...[
          // Coverage assumption: the overlay pages letterbox on the same
          // background as the PageView, so the underlayer is invisible for
          // loaded pages. A mid-fade swipe can move the underlying PageView,
          // but the _isFading guard in onPageChanged keeps state correct and
          // jumpToPage restores it.
          _buildFadeOverlay(
            _fadingFromPage,
            const Key('reader.fadeFrom'),
            (_) => _fadeFromTransform,
          ),
          FadeTransition(
            opacity: _fadeController!,
            child: _buildFadeOverlay(
              _fadingToPage,
              const Key('reader.fadeTo'),
              (vp) =>
                  widget.landingTransformFor?.call(_fadingToPage, vp) ??
                  Matrix4.identity(),
            ),
          ),
        ],
        if (curl != null && (curl.sheet != null || curl.rendering))
          _buildCurlOverlay(curl),
      ],
    );
  }

  /// [index] still, at its landing transform, on the reader background.
  Widget _buildStill(int index) {
    final child = widget.endCardBuilder != null && index == widget.pageCount
        ? IgnorePointer(child: widget.endCardBuilder!(context))
        : _buildFadeOverlay(
            index,
            null,
            (vp) =>
                widget.landingTransformFor?.call(index, vp) ??
                Matrix4.identity(),
          );
    return ColoredBox(color: widget.background, child: child);
  }

  Widget _buildCurlOverlay(_Curl c) {
    final Widget body;
    if (c.rendering) {
      body = Stack(fit: StackFit.expand, children: [
        RepaintBoundary(key: _sheetKey, child: _buildStill(c.to)),
        RawImage(image: c.cover, fit: BoxFit.fill),
      ]);
    } else {
      body = Stack(fit: StackFit.expand, children: [
        // Forward: the next page is uncovered. Back: the PageView (the
        // current page) is the underlayer, so nothing goes here.
        if (c.forward) _buildStill(c.to),
        LayoutBuilder(builder: (context, constraints) {
          final size = constraints.biggest;
          // Every curl paints as a forward turn: a back turn is one played
          // in reverse (progress runs 1 → 0), so the previous page curls back
          // down under the finger. Only the drag maths uses c.direction.
          final geometry = CurlGeometry(
              size: size, rtl: widget.rtl, direction: CurlDirection.forward);
          return AnimatedBuilder(
            animation: _curlController!,
            builder: (context, _) {
              final p = _curlController!.value;
              final shader = c.shader;
              if (shader == null) {
                // No shader: the same turn as a flat slide.
                return Transform.translate(
                  offset: Offset((widget.rtl ? 1 : -1) * p * size.width, 0),
                  child: RawImage(image: c.sheet, fit: BoxFit.fill),
                );
              }
              return CustomPaint(
                size: size,
                painter: PageCurlPainter(
                  shader: shader,
                  sheet: c.sheet!,
                  geometry: geometry,
                  progress: p,
                  dy: c.dy,
                  paper: _paper,
                ),
              );
            },
          );
        }),
      ]);
    }
    return Positioned.fill(
      key: const Key('reader.curlOverlay'),
      child: IgnorePointer(child: body),
    );
  }
}
