import 'dart:ui' show Canvas, Color, Offset, Paint, Rect;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import 'element.dart';

/// Container element: draws no content itself; handles transforms, clipping, opacity, and child recursion.
class GroupElement extends Element {
  GroupElement({super.id});

  Rect _bounds = Rect.zero;
  Rect _hitBounds = Rect.zero;

  /// The union computed by [update]; [Rect.zero] before [update] is called.
  ///
  /// This is the **untransformed union of the children’s local rectangles**: neither this
  /// element's [transform] nor the children's `transform` is applied. Callers that need a rectangle in parent coordinates (layer bounds / dirty regions) convert it themselves.
  @override
  Rect get boundingRect => _bounds;

  /// Calls `update()` on each child in turn and unions their [boundingRect]s as-is; [Rect.zero] when there are no children.
  ///
  /// Note: the union does **not** multiply in the children’s `transform`, consistent with
  /// the “transform-free” convention of [Element.boundingRect]; do not secretly convert here, or the parent layer will convert twice.
  @override
  void update() {
    Rect? union;
    Rect? hitUnion;
    for (final child in children) {
      child.update();
      final rect = child.boundingRect;
      // Skip empty elements’ Rect.zero so the origin is not mistakenly merged into the bounding box.
      if (rect != Rect.zero) {
        union = union == null ? rect : union.expandToInclude(rect);
      }
      final hit = child.hitBounds;
      if (hit != Rect.zero) {
        hitUnion = hitUnion == null ? hit : hitUnion.expandToInclude(hit);
      }
    }
    _bounds = union ?? Rect.zero;
    _hitBounds = hitUnion ?? Rect.zero;
  }

  /// Union of the subtree's hit regions, including leaf elements' expanded [Element.hitBounds].
  ///
  /// The parent container’s hit pre-filter reads this rectangle; otherwise a legend arrow expanded to 32×32 would be
  /// excluded outright by an ancestor that only computes from the paint bounding box.
  @override
  Rect get hitBounds => _hitBounds;

  @override
  void paint(Canvas canvas) {
    if (!visible) return;
    final saveCount = canvas.getSaveCount();
    canvas.save();
    if (opacity < 1.0) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    }
    if (!transform.isIdentity()) {
      canvas.transform(transform.storage);
    }
    final clip = clipRect;
    if (clip != null) {
      canvas.clipRect(clip);
    }
    for (final child in children) {
      if (child.visible) child.paint(canvas);
    }
    canvas.restoreToCount(saveCount);
  }

  /// The argument is a point in the **parent node's local coordinate system**: first restore it to this node's local coordinates
  /// with the inverse of this element's [transform], then clip and recurse into children; later-painted elements are on top, so hit testing runs in reverse order and the first hit returns true.
  /// Points passed to children stay in this node’s local coordinates; each child inverts them itself.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    for (var i = children.length - 1; i >= 0; i--) {
      final child = children[i];
      if (!child.visible || !child.hitTestEnabled) continue;
      // When the transform is the identity, the bounding box can quickly exclude misses; with a transform, leave the decision to the child.
      // Use hitBounds instead of boundingRect: leaf elements may have expanded their hit area.
      if (child.transform.isIdentity() && !child.hitBounds.contains(point)) {
        continue;
      }
      if (child.hitTest(point)) return true;
    }
    return false;
  }

  /// Parent-local coordinates → this element’s local coordinates; returns null when the matrix is not invertible (degenerate transform).
  Offset? _toLocal(Offset point) {
    if (transform.isIdentity()) return point;
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }
}
