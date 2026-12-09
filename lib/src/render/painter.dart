import 'dart:ui' show Canvas, Size;

import 'package:flutter/rendering.dart' show CustomPainter;

import '../render/chart_layer.dart';
import '../render/scene.dart';

/// A painter that draws **one layer** of a [ChartScene] onto a [Canvas].
///
/// The scene is owned by the caller; the painter only reads it. Actual painting and
/// dirty-region clearing are done by [ChartScene.paintLayer], so the painter itself
/// is stateless and can be rebuilt at any time. Each layer gets its own [ChartPainter]
/// instance, placed by `ChartView` in a separate `RepaintBoundary`; an animation only repaints the layers it dirties.
class ChartPainter extends CustomPainter {
  const ChartPainter({required this.scene, required this.layer});

  /// The scene being painted, owned by the caller; the painter does not manage its lifecycle.
  final ChartScene scene;

  /// The layer this painter is responsible for.
  final ChartLayer layer;

  @override
  void paint(Canvas canvas, Size size) {
    scene.paintLayer(layer, canvas);
  }

  /// A repaint is needed when the scene changed (rebuilt externally) or this layer still has a dirty region.
  ///
  /// Dirty regions are cleared inside [ChartScene.paintLayer], so a freshly painted painter
  /// returns `false` next time and is not repainted just because the parent widget rebuilt.
  @override
  bool shouldRepaint(covariant ChartPainter oldDelegate) {
    if (!identical(oldDelegate.scene, scene)) return true;
    if (oldDelegate.layer != layer) return true;
    final dirty = scene.dirtyOf(layer);
    return dirty.needsFullRepaint || !dirty.isEmpty;
  }
}
