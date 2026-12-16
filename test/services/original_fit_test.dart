import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/services/page_transform_calculator.dart';

/// 'original' fit: one image pixel per device pixel.
void main() {
  test('original size is 100 percent', () {
    final t = calculatePageTransforms(
      containRect: const Rect.fromLTWH(325, 0, 650, 1000),
      viewportSize: const Size(1300, 1000),
      isSpread: false,
      isPortrait: false,
      isRtl: false,
      fitMode: 'original',
      imageSize: const Size(1950, 3000),
      devicePixelRatio: 2,
    );
    expect(t.first.entry(0, 0), closeTo(1.5, 1e-9));
  });

  test('original without image size is identity', () {
    final t = calculatePageTransforms(
      containRect: const Rect.fromLTWH(325, 0, 650, 1000),
      viewportSize: const Size(1300, 1000),
      isSpread: false,
      isPortrait: false,
      isRtl: false,
      fitMode: 'original',
    );
    expect(t, [Matrix4.identity()]);
  });
}
