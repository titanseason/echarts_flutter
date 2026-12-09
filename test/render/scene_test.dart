import 'dart:ui'
    show
        Canvas,
        Color,
        ImageByteFormat,
        Offset,
        Paint,
        Path,
        PictureRecorder,
        Rect,
        Size;

import 'package:echarts_flutter/src/animation/animator.dart';
import 'package:echarts_flutter/src/animation/tween.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/rendering.dart' show Matrix4;
import 'package:flutter_test/flutter_test.dart';

PathElement _rect(double left, double top, double width, double height) =>
    PathElement(
      path: Path()..addRect(Rect.fromLTWH(left, top, width, height)),
      fill: Paint(),
    );

void main() {
  test('layer root receives invalidator', () {
    final scene = ChartScene();
    final root = GroupElement()..add(_rect(0, 0, 10, 10));
    // The dirty region uses bounding-box geometry; compute the bounding box before mounting.
    root.update();
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(100, 100), 1);
    // resize marks the whole frame for repaint; clear it first, then verify the invalidator is connected on its own.
    scene.dirtyOf(ChartLayer.series).clear();
    root.children.first.markNeedsPaint();
    final dirty = scene.dirtyOf(ChartLayer.series);
    expect(dirty.needsFullRepaint, isFalse);
    expect(dirty.isEmpty, isFalse);
  });

  test('zero size skips painting', () {
    final scene = ChartScene()..resize(Size.zero, 1);
    expect(
      scene.paintLayer(ChartLayer.series, Canvas(PictureRecorder())),
      isFalse,
    );
  });

  test('hit test prefers foreground', () {
    final scene = ChartScene();
    final back = _rect(0, 0, 50, 50);
    final front = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, back);
    scene.setLayerRoot(ChartLayer.foreground, front);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), same(front));
    expect(scene.hitTest(const Offset(25, 25)), same(back));
  });

  test('hit test falls back to background last', () {
    final scene = ChartScene();
    final background = _rect(0, 0, 50, 50);
    final series = _rect(40, 40, 10, 10);
    scene.setLayerRoot(ChartLayer.background, background);
    scene.setLayerRoot(ChartLayer.series, series);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(45, 45)), same(series));
    expect(scene.hitTest(const Offset(5, 5)), same(background));
    expect(scene.hitTest(const Offset(90, 90)), isNull);
  });

  test('hit test returns the deepest element of a group', () {
    final scene = ChartScene();
    final child = _rect(0, 0, 10, 10);
    final root = GroupElement()..add(child);
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), same(child));
  });

  test('toggling hitTestEnabled invalidates the hit cache', () {
    final scene = ChartScene();
    final leaf = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, leaf);
    scene.resize(const Size(100, 100), 1);

    expect(scene.hitTest(const Offset(5, 5)), same(leaf));
    // Consecutive hits at the same position go through the cache; toggling the hit switch must invalidate the cache immediately.
    leaf.hitTestEnabled = false;
    expect(scene.hitTest(const Offset(5, 5)), isNull);
    leaf.hitTestEnabled = true;
    expect(scene.hitTest(const Offset(5, 5)), same(leaf));
  });

  // An un-updated GroupElement's bounding box is Rect.zero, so hit pre-screening blocks all children.
  // ChartScene.hitTest must update the layer root first, or nested groups are unreachable.
  test('hit test reaches a leaf under a nested group', () {
    final scene = ChartScene();
    final leaf = _rect(10, 10, 10, 10);
    final inner = GroupElement()..add(leaf);
    final outer = GroupElement()..add(inner);
    scene.setLayerRoot(ChartLayer.series, outer);
    scene.resize(const Size(100, 100), 1);

    // Key point: at this moment neither the inner nor the outer group has been updated, so both bounding boxes are Rect.zero.
    expect(inner.boundingRect, Rect.zero);
    expect(scene.hitTest(const Offset(15, 15)), same(leaf));
  });

  test('paintLayer updates the tree before painting', () {
    final scene = ChartScene();
    final leaf = _rect(10, 10, 10, 10);
    final root = GroupElement()..add(GroupElement()..add(leaf));
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(100, 100), 1);

    final recorder = PictureRecorder();
    expect(scene.paintLayer(ChartLayer.series, Canvas(recorder)), isTrue);
    recorder.endRecording().dispose();
    // Call update() before drawing: after drawing, bounding boxes have converged to leaf geometry.
    expect(root.boundingRect, const Rect.fromLTWH(10, 10, 10, 10));
  });

  test('resize marks all layers dirty', () {
    final scene = ChartScene()..resize(const Size(100, 100), 1);
    scene.dirtyOf(ChartLayer.background).clear();
    scene.dirtyOf(ChartLayer.series).clear();
    scene.resize(const Size(200, 100), 1);
    expect(scene.dirtyOf(ChartLayer.background).needsFullRepaint, isTrue);
    expect(scene.dirtyOf(ChartLayer.series).needsFullRepaint, isTrue);
    expect(scene.dirtyOf(ChartLayer.foreground).needsFullRepaint, isTrue);
    expect(scene.size, const Size(200, 100));
  });

  test('hit test result is cached until invalidated', () {
    final scene = ChartScene();
    final target = _rect(0, 0, 50, 50);
    scene.setLayerRoot(ChartLayer.series, target);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), same(target));
    expect(scene.hitTest(const Offset(5, 5)), same(target)); // hit cache
    scene.clearHitCache();
    expect(scene.hitTest(const Offset(5, 5)), same(target));
  });

  test('markNeedsPaint invalidates the hit cache', () {
    final scene = ChartScene();
    final target = _rect(0, 0, 50, 50);
    scene.setLayerRoot(ChartLayer.series, target);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), same(target));

    // Move the primitive away: markNeedsPaint must invalidate the previous round's cache, or the target is still returned.
    target.path = Path()..addRect(const Rect.fromLTWH(60, 60, 10, 10));
    expect(scene.hitTest(const Offset(5, 5)), isNull);
    expect(scene.hitTest(const Offset(65, 65)), same(target));
  });

  test('resize invalidates the hit cache', () {
    final scene = ChartScene();
    final target = _rect(0, 0, 50, 50);
    scene.setLayerRoot(ChartLayer.series, target);
    scene.resize(const Size(100, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), same(target));
    target.visible = false; // does not trigger markNeedsPaint (direct field change)
    scene.resize(const Size(120, 100), 1);
    expect(scene.hitTest(const Offset(5, 5)), isNull);
  });

  test('paintLayer paints and clears the dirty region', () {
    final scene = ChartScene();
    scene.setLayerRoot(ChartLayer.series, _rect(0, 0, 10, 10));
    scene.resize(const Size(100, 100), 1);
    expect(scene.dirtyOf(ChartLayer.series).needsFullRepaint, isTrue);

    final recorder = PictureRecorder();
    expect(scene.paintLayer(ChartLayer.series, Canvas(recorder)), isTrue);

    final dirty = scene.dirtyOf(ChartLayer.series);
    expect(dirty.needsFullRepaint, isFalse);
    expect(dirty.isEmpty, isTrue);
    recorder.endRecording().dispose();
  });

  test('setLayerRoot detaches the previous root', () {
    final scene = ChartScene();
    final old = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, old);
    expect(old.invalidator, isNotNull); // connected to this layer's dirty region after mounting

    final replacement = _rect(0, 0, 20, 20);
    scene.setLayerRoot(ChartLayer.series, replacement);
    expect(scene.layerRoot(ChartLayer.series), same(replacement));
    expect(old.invalidator, isNull); // old root already detached

    // The old root is already disconnected from the scene: further invalidation must not dirty this layer.
    scene.resize(const Size(100, 100), 1);
    final dirty = scene.dirtyOf(ChartLayer.series)..clear();
    old.markNeedsPaint();
    expect(dirty.needsFullRepaint, isFalse);
    expect(dirty.isEmpty, isTrue);
  });

  test('layer root can be removed', () {
    final scene = ChartScene()..resize(const Size(100, 100), 1);
    final root = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, root);
    scene.setLayerRoot(ChartLayer.series, null);
    expect(scene.layerRoot(ChartLayer.series), isNull);
    expect(root.invalidator, isNull);
    final recorder = PictureRecorder();
    expect(scene.paintLayer(ChartLayer.series, Canvas(recorder)), isTrue);
    recorder.endRecording().dispose();
  });

  test('leaf invalidation dirties only the leaf bounds', () {
    final scene = ChartScene();
    final leaf = _rect(20, 20, 30, 30);
    scene.setLayerRoot(ChartLayer.series, leaf);
    scene.resize(const Size(200, 200), 1);
    scene.dirtyOf(ChartLayer.series).clear();

    leaf.markNeedsPaint();

    final dirty = scene.dirtyOf(ChartLayer.series);
    expect(dirty.needsFullRepaint, isFalse);
    // Only the leaf's own bounding box is dirtied, not the whole layer (0,0)-(200,200).
    expect(dirty.regions.single, const Rect.fromLTWH(20, 20, 30, 30));
  });

  test('leaf invalidation folds ancestor transforms into layer space', () {
    final scene = ChartScene();
    final group = GroupElement()
      ..transform = Matrix4.translationValues(100, 50, 0);
    final leaf = _rect(0, 0, 10, 10);
    group.add(leaf);
    group.update();
    scene.setLayerRoot(ChartLayer.series, group);
    scene.resize(const Size(300, 300), 1);
    scene.dirtyOf(ChartLayer.series).clear();

    leaf.markNeedsPaint();

    final dirty = scene.dirtyOf(ChartLayer.series);
    expect(dirty.needsFullRepaint, isFalse);
    // The dirty region must be in layer coordinates: the parent group's translation must be folded in, or drawing is missed.
    expect(dirty.regions.single, const Rect.fromLTWH(100, 50, 10, 10));
  });

  test('group invalidation falls back to a full repaint', () {
    final scene = ChartScene();
    final group = GroupElement()..add(_rect(0, 0, 10, 10));
    group.update();
    scene.setLayerRoot(ChartLayer.series, group);
    scene.resize(const Size(100, 100), 1);
    scene.dirtyOf(ChartLayer.series).clear();

    // A group bounding box may be stale and cannot safely converge to some rect.
    group.markNeedsPaint();

    final dirty = scene.dirtyOf(ChartLayer.series);
    expect(dirty.needsFullRepaint, isTrue);
    expect(dirty.regions, isEmpty);
  });

  test('elementCount counts every layer and feeds the animation driver', () {
    final scene = ChartScene();
    final group = GroupElement()
      ..add(_rect(0, 0, 10, 10))
      ..add(_rect(10, 10, 10, 10));
    scene.setLayerRoot(ChartLayer.series, group);
    scene.setLayerRoot(ChartLayer.foreground, _rect(0, 0, 5, 5));
    expect(scene.elementCount, 4); // 2 paths + 1 group + 1 path

    var applied = 0;
    scene.animations.add(Animator(
      durationMs: 100,
      tweens: const [DoubleTween(0, 1)],
      onApply: () => applied++,
    ));
    expect(scene.advance(50), isTrue);
    expect(applied, 1);
    expect(scene.animations.elementCount, scene.elementCount);
  });

  test('dispose clears layers, dirty regions and animations', () {
    final scene = ChartScene();
    final root = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(100, 100), 1);
    scene.animations.add(Animator(
      durationMs: 100,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {},
    ));

    scene.dispose();

    expect(scene.layerRoot(ChartLayer.series), isNull);
    expect(root.invalidator, isNull);
    expect(scene.dirtyOf(ChartLayer.series).isEmpty, isTrue);
    expect(scene.dirtyOf(ChartLayer.series).needsFullRepaint, isFalse);
    expect(scene.animations.isIdle, isTrue);
    // A disposed scene must no longer throw to the outside.
    root.markNeedsPaint();
    expect(scene.hitTest(const Offset(5, 5)), isNull);
  });

  test('notifies listeners on resize, layer root change and invalidation', () {
    final scene = ChartScene();
    var notifications = 0;
    scene.addListener(() => notifications++);

    scene.resize(const Size(100, 100), 1);
    expect(notifications, 1);

    final root = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, root);
    expect(notifications, 2);

    // Notifications fire only on "clean -> dirty": setLayerRoot already dirtied this layer, so draw once first.
    final firstRecorder = PictureRecorder();
    scene.paintLayer(ChartLayer.series, Canvas(firstRecorder));
    expect(notifications, 2); // drawing does not notify

    root.markNeedsPaint();
    expect(notifications, 3);

    // Drawing only clears the dirty region without notifying: otherwise the paint would schedule another frame inside its own paint, self-triggering repaints.
    final secondRecorder = PictureRecorder();
    scene.paintLayer(ChartLayer.series, Canvas(secondRecorder));
    expect(notifications, 3);
    firstRecorder.endRecording().dispose();
    secondRecorder.endRecording().dispose();
  });

  test('addAnimation notifies so an idle ticker can be restarted', () {
    final scene = ChartScene();
    var notifications = 0;
    scene.addListener(() => notifications++);

    scene.addAnimation(Animator(
      durationMs: 100,
      tweens: const [DoubleTween(0, 1)],
      onApply: () {},
    ));
    expect(notifications, 1);
    expect(scene.animations.isIdle, isFalse);
  });

  test('does not notify after dispose', () {
    final scene = ChartScene();
    final root = _rect(0, 0, 10, 10);
    scene.setLayerRoot(ChartLayer.series, root);

    var notifications = 0;
    scene.addListener(() => notifications++);
    scene.dispose();
    expect(notifications, 0);

    // Late invalidations / size changes must no longer notify listeners.
    root.markNeedsPaint();
    scene.resize(const Size(10, 10), 2);
    expect(notifications, 0);

    // Repeated dispose is still safe.
    scene.dispose();
    expect(notifications, 0);
  });

  // add / remove change visible pixels and must dirty their layer, or newly added primitives do not appear.
  test('adding a child to an attached group dirties its layer', () {
    final scene = ChartScene();
    final group = GroupElement()..add(_rect(0, 0, 10, 10));
    scene.setLayerRoot(ChartLayer.series, group);
    scene.resize(const Size(100, 100), 1);
    scene.dirtyOf(ChartLayer.series).clear();

    group.add(_rect(0, 0, 5, 5));

    final dirty = scene.dirtyOf(ChartLayer.series);
    // Group invalidation is conservatively treated as a full-frame repaint; the point is "no longer clean".
    expect(dirty.needsFullRepaint || !dirty.isEmpty, isTrue);

    scene.dirtyOf(ChartLayer.series).clear();
    group.remove(group.children.last);
    final afterRemove = scene.dirtyOf(ChartLayer.series);
    expect(afterRemove.needsFullRepaint || !afterRemove.isEmpty, isTrue);
  });

  // N invalidations within one frame need only 1 notification: listeners repaint on it, with the range decided by the dirty region.
  test('multiple invalidations on a clean layer notify exactly once', () {
    final scene = ChartScene();
    final group = GroupElement();
    for (var i = 0; i < 20; i++) {
      group.add(_rect(i * 5.0, 0, 4, 4));
    }
    scene.setLayerRoot(ChartLayer.series, group);
    scene.resize(const Size(200, 200), 1);
    scene.dirtyOf(ChartLayer.series).clear();

    var notifications = 0;
    scene.addListener(() => notifications++);

    for (final child in group.children) {
      child.markNeedsPaint();
    }
    expect(notifications, 1);

    // After the layer is drawn it is clean again; only the next invalidation notifies again.
    final recorder = PictureRecorder();
    scene.paintLayer(ChartLayer.series, Canvas(recorder));
    recorder.endRecording().dispose();
    group.children.first.markNeedsPaint();
    expect(notifications, 2);
  });

  test('paintLayer clips to the scene size', () async {
    final scene = ChartScene();
    // Primitives drawn outside the canvas: without clipping they are visible to other layers / bounds.
    final root = GroupElement()
      ..add(PathElement(
        path: Path()..addRect(const Rect.fromLTWH(0, 0, 200, 200)),
        fill: Paint()..color = const Color(0xFF00FF00),
      ));
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(20, 20), 1);

    final recorder = PictureRecorder();
    scene.paintLayer(ChartLayer.series, Canvas(recorder));
    final image = await recorder.endRecording().toImage(40, 40);
    final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();

    // Outside 20x20 (x=30, y=10) there must be no pixels at all.
    expect(bytes[(10 * 40 + 30) * 4 + 3], 0);
    image.dispose();
  });

  test('toImage renders the scene at its pixel size', () async {
    final scene = ChartScene();
    scene.setLayerRoot(
      ChartLayer.series,
      _rect(0, 0, 10, 10)
        ..fill = (Paint()..color = const Color(0xFFFF0000)),
    );
    scene.resize(const Size(100, 60), 1);

    final image = await scene.toImage();
    expect(image.width, 100);
    expect(image.height, 60);
    final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    // Primitives cover the top-left 10x10.
    expect(bytes[(5 * 100 + 5) * 4 + 3], greaterThan(200));
    // Blank areas stay transparent.
    expect(bytes[(50 * 100 + 50) * 4 + 3], 0);
    // All three layers are drawn and cleaned: no need to draw again immediately.
    expect(scene.dirtyOf(ChartLayer.series).isEmpty, isTrue);
    expect(scene.dirtyOf(ChartLayer.series).needsFullRepaint, isFalse);
    image.dispose();
  });

  test('toImage scales by the device pixel ratio', () async {
    final scene = ChartScene()..resize(const Size(30, 20), 2);
    final image = await scene.toImage();
    expect(image.width, 60);
    expect(image.height, 40);
    image.dispose();
  });

  test('toImage rejects a zero-size scene', () {
    final scene = ChartScene();
    expect(scene.toImage, throwsStateError);
  });

  test('setTheme marks all layers dirty and notifies once', () {
    final scene = ChartScene();
    var notified = 0;
    scene.addListener(() => notified++);
    scene.resize(const Size(100, 100), 1);
    for (final layer in ChartLayer.values) {
      scene.dirtyOf(layer).clear();
    }
    notified = 0;

    scene.setTheme(ThemeModel.dark);

    expect(scene.theme, ThemeModel.dark);
    for (final layer in ChartLayer.values) {
      expect(scene.dirtyOf(layer).needsFullRepaint, isTrue);
    }
    expect(notified, 1);
  });

  test('setting the same theme is a no-op', () {
    final scene = ChartScene();
    var notified = 0;
    scene.addListener(() => notified++);
    scene.setTheme(ThemeModel.light);
    expect(notified, 0);
  });
}
