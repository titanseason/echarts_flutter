import 'dart:ui' show Path, Rect;

import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('add and remove maintain parent link', () {
    final g = GroupElement();
    final c = GroupElement();
    g.add(c);
    expect(c.parent, same(g));
    expect(g.children, [c]);
    g.remove(c);
    expect(c.parent, isNull);
    expect(g.children, isEmpty);
  });

  test('invalidator set after subtree is built reaches descendants', () {
    var calls = 0;
    Element? notified;
    final root = GroupElement();
    final child = GroupElement();
    final grandChild = GroupElement();
    root.add(child);
    child.add(grandChild);

    // A callback injected only after the subtree is built must still reach the deepest node.
    root.invalidator = (element) {
      calls++;
      notified = element;
    };

    grandChild.markNeedsPaint();
    expect(calls, 1);
    // The callback argument is the actually invalidated node (the deepest layer), not the tree root.
    expect(notified, same(grandChild));
  });

  test('markNeedsPaint passes the leaf itself, not the tree root', () {
    Element? notified;
    final root = GroupElement();
    final leaf = PathElement(
      path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
    );
    root.add(leaf);
    root.invalidator = (element) => notified = element;

    leaf.markNeedsPaint();

    expect(notified, same(leaf));
    expect(notified, isNot(same(root)));
  });

  test('detached markNeedsPaint does not throw', () {
    final e = GroupElement();
    expect(e.markNeedsPaint, returnsNormally);
  });

  // Adding / removing child nodes changes visible pixels: add / remove must trigger one repaint mark at the end.
  test('add and remove notify the tree root invalidator', () {
    Element? notified;
    final root = GroupElement()..update();
    root.invalidator = (element) => notified = element;
    final child = PathElement(path: Path()..addRect(const Rect.fromLTWH(0, 0, 5, 5)));

    root.add(child);
    expect(notified, same(root));
    notified = null;

    root.remove(child);
    expect(notified, same(root));
  });
}
