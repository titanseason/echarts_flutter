import 'dart:math' as math;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, RRect, Radius, Size;

import 'package:flutter/painting.dart'
    show BorderRadius, MatrixUtils, TextPainter;
import 'package:flutter/rendering.dart' show Matrix4;

import '../text/rich_text_measurer.dart';
import '../text/rich_text_spec.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import 'element.dart';

/// Leaf element: draws a rich-text label with per-segment styles.
///
/// Alongside [TextElement], not a replacement for it: labels without `rich` still go through [TextElement] /
/// [TextSpec], with size, positioning, and paint results completely unchanged.
///
/// Sizes come from [RichTextMeasurer]; each token's character width / height still comes from [TextMeasurer].
/// The whole text participates in hit testing as a rectangle; no glyph-level hit testing.
class RichTextElement extends Element {
  RichTextElement({
    super.id,
    required TextMeasurer measurer,
    required RichTextSpec spec,
    Offset offset = Offset.zero,
    RichTextMeasurer richMeasurer = const RichTextMeasurer(),
  })  : _measurer = measurer,
        _richMeasurer = richMeasurer,
        _spec = spec,
        _offset = offset;

  final TextMeasurer _measurer;
  final RichTextMeasurer _richMeasurer;
  RichTextSpec _spec;
  Offset _offset;

  RichTextLayout? _layout;

  TextMeasurer get measurer => _measurer;

  RichTextSpec get spec => _spec;

  set spec(RichTextSpec value) {
    if (_spec == value) return;
    _spec = value;
    _layout = null;
    markNeedsPaint();
  }

  /// The top-left position of the text's outer box, in local coordinates.
  Offset get offset => _offset;

  set offset(Offset value) {
    if (_offset == value) return;
    _offset = value;
    markNeedsPaint();
  }

  /// The layout result (including each token’s position), computed on demand and cached.
  RichTextLayout get layout =>
      _layout ??= _richMeasurer.layout(_spec, _measurer);

  /// The layout size used for anchor positioning (excluding overflowing token boxes).
  Size get size => layout.size;

  /// The actual painted range: the union of the block rectangle and all token boxes.
  ///
  /// Positioning still uses [size]; when `lineHeight` is smaller than a token box’s height, the text / background overflows
  /// the outer box, so the bounding box must cover the overflowing part, or dirty regions and hit testing will miss it.
  @override
  Rect get boundingRect => layout.paintBounds.shift(_offset);

  /// Reuses the cache when already laid out; a spec change clears the cache (see the [spec] setter).
  @override
  void update() {
    _layout ??= _richMeasurer.layout(_spec, _measurer);
  }

  @override
  void paint(Canvas canvas) {
    if (!visible || opacity <= 0 || _spec.isEmpty) return;
    final saveCount = canvas.getSaveCount();
    canvas.save();
    try {
      if (!transform.isIdentity()) {
        canvas.transform(transform.storage);
      }
      final clip = clipRect;
      if (clip != null) {
        canvas.clipRect(clip);
      }
      if (opacity < 1.0) {
        canvas.saveLayer(
            null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
      }

      final layout = this.layout;
      // The whole-block background (label.backgroundColor) is painted first, segment backgrounds on top of it.
      _paintBackground(canvas, _offset & layout.size, _spec.backgroundColor,
          _spec.borderRadius);
      for (final line in layout.lines) {
        for (final token in line.tokens) {
          if (token.span.backgroundColor != null) {
            _paintBackground(
              canvas,
              token.box.shift(_offset),
              token.span.backgroundColor,
              token.span.borderRadius,
            );
          }
          if (token.text.isEmpty) continue;
          final TextPainter painter = _measurer.layout(
            TextSpec(text: token.text, style: token.span.style),
          );
          try {
            painter.paint(canvas, _offset + token.textOffset);
          } finally {
            painter.dispose();
          }
        }
      }
    } finally {
      canvas.restoreToCount(saveCount);
    }
  }

  /// The argument is in the **parent node's local coordinate system**: first restore it with
  /// the inverse of this element's [transform], then clip and test rectangle containment. The whole text is treated as a rectangular region, with no glyph-level hit testing.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    return boundingRect.contains(point);
  }

  Offset? _toLocal(Offset point) {
    if (transform.isIdentity()) return point;
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }

  static void _paintBackground(
    Canvas canvas,
    Rect rect,
    Color? color,
    BorderRadius borderRadius,
  ) {
    if (color == null || color.alpha == 0 || rect.isEmpty) return;
    final paint = Paint()..color = color;
    if (borderRadius == BorderRadius.zero) {
      canvas.drawRect(rect, paint);
      return;
    }
    final maxX = math.max(
      math.max(borderRadius.topLeft.x, borderRadius.topRight.x),
      math.max(borderRadius.bottomRight.x, borderRadius.bottomLeft.x),
    );
    final maxY = math.max(
      math.max(borderRadius.topLeft.y, borderRadius.topRight.y),
      math.max(borderRadius.bottomRight.y, borderRadius.bottomLeft.y),
    );
    // Consistent with ECharts' border-radius normalization: when a radius exceeds half the box's width / height, scale all corners by the same factor,
    // instead of clamping each corner independently (which would change the four corners’ relative shapes).
    final scaleX = maxX > rect.width / 2 ? rect.width / 2 / maxX : 1.0;
    final scaleY = maxY > rect.height / 2 ? rect.height / 2 / maxY : 1.0;
    Radius scaled(Radius radius) =>
        Radius.elliptical(radius.x * scaleX, radius.y * scaleY);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        rect,
        topLeft: scaled(borderRadius.topLeft),
        topRight: scaled(borderRadius.topRight),
        bottomRight: scaled(borderRadius.bottomRight),
        bottomLeft: scaled(borderRadius.bottomLeft),
      ),
      paint,
    );
  }
}
