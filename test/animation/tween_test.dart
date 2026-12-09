import 'dart:ui';

import 'package:echarts_flutter/src/animation/tween.dart';
import 'package:echarts_flutter/src/animation/animation_defaults.dart';
import 'package:flutter/animation.dart' show Curves;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('double tween interpolates', () {
    const t = DoubleTween(0, 10);
    expect(t.lerp(0), 0);
    expect(t.lerp(0.5), 5);
    expect(t.lerp(1), 10);
  });

  test('color tween interpolates channels', () {
    const t = ColorTween(Color(0xFF000000), Color(0xFFFFFFFF));
    final mid = t.lerp(0.5);
    expect(mid.value, isNotNull);
    expect(mid.value < 0xFFFFFFFF, isTrue);
    expect(mid.value > 0xFF000000, isTrue);
    expect(t.lerp(0).value, 0xFF000000);
    expect(t.lerp(1).value, 0xFFFFFFFF);
  });

  test('path tween rejects mismatched point counts', () {
    final a = Path()
      ..moveTo(0, 0)
      ..lineTo(10, 0);
    final b = Path()
      ..moveTo(0, 0)
      ..lineTo(10, 0)
      ..lineTo(20, 0);
    final tween = PathTween(a, b);
    // The decision is independent of t: neither endpoint may fall back to the real path, otherwise the same animation would
    // flicker between "morph" and "fade".
    expect(tween.lerp(0), isNull);
    expect(tween.lerp(0.001), isNull);
    expect(tween.lerp(0.5), isNull);
    expect(tween.lerp(0.999), isNull);
    expect(tween.lerp(1), isNull);
  });

  test('path tween lerps paths with matching contour length', () {
    final a = Path()
      ..moveTo(0, 0)
      ..lineTo(10, 0);
    final b = Path()
      ..moveTo(0, 10)
      ..lineTo(10, 10);
    final tween = PathTween(a, b);
    final mid = tween.lerp(0.5);
    expect(mid, isNotNull);
    final bounds = mid!.getBounds();
    expect(bounds.width, closeTo(10, 0.5));
    // A true intermediate value: neither endpoint path's one-sided bounds can yield both top=5 and height=0.
    expect(bounds.top, closeTo(5, 0.5));
    expect(bounds.bottom, closeTo(5, 0.5));
    expect(bounds.height, closeTo(0, 0.5));
    // Endpoints take the same morph branch, keeping the shape consistent.
    expect(tween.lerp(0)!.getBounds().top, closeTo(0, 0.5));
    expect(tween.lerp(1)!.getBounds().top, closeTo(10, 0.5));
  });

  test('path tween returns null when a side is missing', () {
    final a = Path()
      ..moveTo(0, 0)
      ..lineTo(10, 0);
    expect(const PathTween(null, null).lerp(0.5), isNull);
    expect(PathTween(a, null).lerp(0.5), isNull);
    expect(PathTween(null, a).lerp(0.5), isNull);
  });

  test('defaults match echarts animation options', () {
    expect(kDefaultAnimationDurationMs, 1000);
    expect(kDefaultAnimationDurationUpdateMs, 500);
    expect(kDefaultAnimationEasing, Curves.easeInOutCubic);
    expect(kDefaultAnimationEasingUpdate, Curves.easeInOutCubic);
  });
}
