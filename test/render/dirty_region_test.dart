import 'dart:ui' show Rect;

import 'package:echarts_flutter/src/render/dirty_region.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('starts empty', () {
    expect(DirtyRegion().isEmpty, isTrue);
  });

  test('merges overlapping rects', () {
    final d = DirtyRegion()
      ..add(const Rect.fromLTRB(0, 0, 10, 10))
      ..add(const Rect.fromLTRB(5, 5, 15, 15));
    expect(d.regions.length, 1);
    expect(d.regions.single, const Rect.fromLTRB(0, 0, 15, 15));
  });

  test('merges nearby rects within 4px', () {
    final d = DirtyRegion()
      ..add(const Rect.fromLTRB(0, 0, 10, 10))
      ..add(const Rect.fromLTRB(12, 0, 20, 10));
    expect(d.regions.length, 1);
  });

  test('keeps rects farther apart than 4px separate', () {
    final d = DirtyRegion()
      ..add(const Rect.fromLTRB(0, 0, 10, 10))
      ..add(const Rect.fromLTRB(20, 0, 30, 10));
    expect(d.regions.length, 2);
  });

  test('falls back to full repaint beyond 8 regions', () {
    final d = DirtyRegion();
    for (var i = 0; i < 12; i++) {
      d.add(Rect.fromLTWH(i * 100.0, 0, 10, 10));
    }
    expect(d.needsFullRepaint, isTrue);
  });

  test('clear resets', () {
    final d = DirtyRegion()..add(const Rect.fromLTRB(0, 0, 1, 1));
    d.clear();
    expect(d.isEmpty, isTrue);
    expect(d.needsFullRepaint, isFalse);
  });

  test('markFullRepaint forces a full repaint and drops tracked rects', () {
    final d = DirtyRegion()
      ..add(const Rect.fromLTRB(0, 0, 10, 10))
      ..markFullRepaint();
    expect(d.needsFullRepaint, isTrue);
    expect(d.regions, isEmpty);
    d.clear();
    expect(d.needsFullRepaint, isFalse);
    expect(d.isEmpty, isTrue);
  });

  test('ignores empty rects', () {
    final d = DirtyRegion()
      ..add(Rect.zero)
      ..add(const Rect.fromLTRB(10, 10, 10, 20))
      ..add(const Rect.fromLTRB(10, 10, 5, 20));
    expect(d.isEmpty, isTrue);
    expect(d.regions, isEmpty);
  });
}
