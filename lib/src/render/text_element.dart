import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

import 'package:flutter/painting.dart' show MatrixUtils, TextPainter;
import 'package:flutter/rendering.dart' show Matrix4;

import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import 'element.dart';

/// Leaf element: draws a run of text at [offset].
///
/// Sizes always come from [TextMeasurer]; this class builds no [TextPainter] measuring
/// logic of its own, sharing metrics with axes and legends. Text is hit-tested as a rectangular region.
class TextElement extends Element {
  TextElement({
    super.id,
    required TextMeasurer measurer,
    required TextSpec spec,
    Offset offset = Offset.zero,
  })  : _measurer = measurer,
        _spec = spec,
        _offset = offset;

  final TextMeasurer _measurer;
  TextSpec _spec;
  Offset _offset;

  /// The measured size cached by [update]; cleared when the spec changes and re-measured on the next read.
  Size? _measured;

  TextMeasurer get measurer => _measurer;

  TextSpec get spec => _spec;

  set spec(TextSpec value) {
    if (_spec == value) return;
    _spec = value;
    _measured = null;
    markNeedsPaint();
  }

  /// The top-left position of the text, in this element's local coordinate system.
  Offset get offset => _offset;

  set offset(Offset value) {
    if (_offset == value) return;
    _offset = value;
    markNeedsPaint();
  }

  /// The measured size translated to [offset]; measured on demand if [update] has not been called.
  @override
  Rect get boundingRect => _offset & (_measured ?? _measurer.measure(_spec));

  /// Re-measures through [TextMeasurer] and caches the size.
  @override
  void update() {
    _measured = _measurer.measure(_spec);
  }

  @override
  void paint(Canvas canvas) {
    if (!visible || opacity <= 0 || _spec.text.isEmpty) return;
    final saveCount = canvas.getSaveCount();
    canvas.save();
    if (!transform.isIdentity()) {
      canvas.transform(transform.storage);
    }
    final clip = clipRect;
    if (clip != null) {
      canvas.clipRect(clip);
    }
    if (opacity < 1.0) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    }
    // Ownership of the painter returned by layout() stays in this method: it is released
    // right after painting, exactly once (try/finally guarantees no native Paragraph leaks even if painting throws).
    final TextPainter painter = _measurer.layout(_spec);
    try {
      painter.paint(canvas, _offset);
    } finally {
      painter.dispose();
      canvas.restoreToCount(saveCount);
    }
  }

  /// The argument is in the **parent node's local coordinate system**: restore it
  /// with the inverse of this element's [transform], then clip and test containment. Text is treated as a single rectangle, with no glyph-level hit testing.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    return boundingRect.contains(point);
  }

  /// Parent-local coordinates → this element’s local coordinates; returns null when the matrix is not invertible (degenerate transform).
  Offset? _toLocal(Offset point) {
    if (transform.isIdentity()) return point;
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }
}
