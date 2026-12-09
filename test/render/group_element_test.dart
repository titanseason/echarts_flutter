import 'dart:ui' show Canvas, Offset, Rect;

import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:flutter/rendering.dart' show Matrix4;
import 'package:flutter_test/flutter_test.dart';

/// Minimal test double: Task 5's `PathElement` is not implemented yet, so a rectangle primitive stands in.
class _RectElement extends Element {
  _RectElement(this.rect);

  final Rect rect;

  @override
  Rect get boundingRect => rect;

  @override
  void update() {}

  @override
  void paint(Canvas canvas) {}

  @override
  bool hitTest(Offset localPoint) => rect.contains(localPoint);
}

void main() {
  test('group bounds union children', () {
    final g = GroupElement()
      ..add(_RectElement(const Rect.fromLTWH(0, 0, 10, 10)))
      ..add(_RectElement(const Rect.fromLTWH(20, 20, 10, 10)));
    g.update();
    expect(g.boundingRect, const Rect.fromLTRB(0, 0, 30, 30));
  });

  test('empty group has zero bounds', () {
    expect(GroupElement().boundingRect, Rect.zero);
  });

  test('markNeedsPaint bubbles to invalidator', () {
    var calls = 0;
    final g = GroupElement()..invalidator = (_) => calls++;
    final c = GroupElement();
    g.add(c);
    // add itself invalidates once (a new child node changes visible pixels); zero it separately, then verify bubbling.
    calls = 0;
    c.markNeedsPaint();
    expect(calls, 1);
  });

  test('hit test respects transform', () {
    final g = GroupElement()..transform = Matrix4.translationValues(100, 0, 0);
    g.add(_RectElement(const Rect.fromLTWH(0, 0, 10, 10)));
    g.update();
    expect(g.hitTest(const Offset(105, 5)), isTrue);
    expect(g.hitTest(const Offset(5, 5)), isFalse);
  });
}
