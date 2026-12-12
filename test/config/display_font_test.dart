import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/app_theme.dart';
import 'package:comic_reader_app/config/comic_style.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/scheme.dart';
import 'package:flutter/material.dart';

const _accent = Color(0xFF0A84FF);

void main() {
  test('fullPop uses Bangers with the handoff letter-spacing', () {
    final t = ComicTokens.of(ComicStyle.fullPop, Scheme.sepiaPaper, _accent);
    final s = AppTheme.displayTextStyle(t);
    expect(s.fontFamily, 'Bangers');
    expect(s.fontWeight, FontWeight.w400);
  });

  test('other styles keep the body face at weight 800', () {
    for (final style in [ComicStyle.off, ComicStyle.inkHalftone]) {
      final t = ComicTokens.of(style, Scheme.sepiaPaper, _accent);
      final s = AppTheme.displayTextStyle(t);
      expect(s.fontFamily, isNot('Bangers'));
      expect(s.fontWeight, FontWeight.w800);
    }
  });

  test('the store wordmark is Sora SemiBold in every comic style', () {
    isStore = true;
    addTearDown(() => isStore = false);
    for (final style in ComicStyle.values) {
      final t = ComicTokens.of(style, Scheme.sepiaPaper, _accent);
      final s = AppTheme.wordmarkStyle(t, fontSize: 40);
      expect(s.fontFamily, 'Sora');
      expect(s.fontWeight, FontWeight.w600);
    }
  });

  test('the personal wordmark keeps the display face', () {
    final t = ComicTokens.of(ComicStyle.fullPop, Scheme.sepiaPaper, _accent);
    expect(AppTheme.wordmarkStyle(t, fontSize: 40).fontFamily, 'Bangers');
  });
}
