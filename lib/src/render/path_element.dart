import 'dart:math' as math;
import 'dart:ui' show Canvas, Color, Offset, Paint, PaintingStyle, Path, Rect;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import 'element.dart';

/// Leaf element: an arbitrary [Path] with optional fill / stroke.
///
/// Geometry is fully determined by [path], so no `update()` recomputation is needed; [boundingRect] takes
/// `path.getBounds()` directly, expanding outward by “half the actually effective stroke width” when stroked, to satisfy
/// the invariant “the bounding box must cover all visible pixels”. The effective width is the larger of this element’s
/// [strokeWidth] and the [stroke] paint's own `strokeWidth`, consistent with painting.
class PathElement extends Element {
  PathElement({
    super.id,
    required Path path,
    Paint? fill,
    Paint? stroke,
    double strokeWidth = 1,
    Rect? hitRect,
    List<double>? dashPattern,
  })  : _path = path,
        _fill = fill,
        _stroke = stroke,
        _strokeWidth = strokeWidth,
        _hitRect = hitRect,
        _dashPattern = dashPattern;

  Path _path;
  Paint? _fill;
  Paint? _stroke;
  double _strokeWidth;
  Rect? _hitRect;
  List<double>? _dashPattern;

  /// Optional custom hit rectangle (in local coordinates).
  ///
  /// Once set, hit testing uses this rectangle directly instead of the [path]'s visible outline; it expands the tap area of thin arrows /
  /// small handles to a touch-friendly size while keeping the painted geometry unchanged.
  Rect? get hitRect => _hitRect;

  set hitRect(Rect? value) {
    if (identical(_hitRect, value)) return;
    _hitRect = value;
    markNeedsPaint();
  }

  /// Dash rhythm (px, cycling as `[dash, gap, ...]`); `null` / an empty list means a solid line.
  ///
  /// Only affects stroke painting; fill and hit testing still use the original [path].
  List<double>? get dashPattern => _dashPattern;

  set dashPattern(List<double>? value) {
    if (identical(_dashPattern, value)) return;
    _dashPattern = value;
    markNeedsPaint();
  }

  Path get path => _path;

  /// Replaces the path and triggers a repaint; geometry takes effect immediately, no [update] needed.
  set path(Path value) {
    if (identical(_path, value)) return;
    _path = value;
    markNeedsPaint();
  }

  Paint? get fill => _fill;

  set fill(Paint? value) {
    if (identical(_fill, value)) return;
    _fill = value;
    markNeedsPaint();
  }

  Paint? get stroke => _stroke;

  set stroke(Paint? value) {
    if (identical(_stroke, value)) return;
    _stroke = value;
    markNeedsPaint();
  }

  /// Stroke geometry width, used only for bounding-box expansion and as a fallback when the caller's stroke paint has no width set.
  double get strokeWidth => _strokeWidth;

  set strokeWidth(double value) {
    if (_strokeWidth == value) return;
    _strokeWidth = value;
    markNeedsPaint();
  }

  /// Effective stroke width: the larger of this element's [strokeWidth] and the stroke paint's own width.
  ///
  /// Painting and the bounding box share this convention, avoiding “painted wider than the bounding box”.
  double get _effectiveStrokeWidth {
    final paintWidth = _stroke?.strokeWidth ?? 0.0;
    return paintWidth > _strokeWidth ? paintWidth : _strokeWidth;
  }

  /// Consistent with zrender: a stroke without fill expands the bounding box by `max(lineWidth, strokeContainThreshold)`
  /// to leave a clickable tolerance for line-like elements.
  static const double strokeContainThreshold = 5.0;

  bool get _hasFill => _fill != null;

  bool get _hasStroke => _stroke != null && _effectiveStrokeWidth > 0;

  double get _hitStrokeWidth => _hasFill
      ? _effectiveStrokeWidth
      : math.max(_effectiveStrokeWidth, strokeContainThreshold);

  /// `path.getBounds()`; with a stroke, expand outward by half the hit-convention width,
  /// consistent with zrender's `Path#getBoundingRect` behavior.
  @override
  Rect get boundingRect {
    final bounds = _path.getBounds();
    if (!_hasStroke) return bounds;
    final width = _hitStrokeWidth;
    if (width <= 0) return bounds;
    return bounds.inflate(width / 2);
  }

  @override
  Rect get hitBounds => _hitRect ?? boundingRect;

  /// No derived geometry; an idempotent no-op.
  @override
  void update() {}

  /// Fill first, then stroke. This element's own [transform] is applied here (child-local → parent-local),
  /// consistent with the [GroupElement] convention of applying only its own transform; no double transform.
  ///
  /// Does not modify any state held by the element: when the stroke paint has no default width, a copy is built per call,
  /// so a caller rewriting the same [Paint] in place (color, shader, etc.) is reflected in the next frame immediately.
  @override
  void paint(Canvas canvas) {
    if (!visible || opacity <= 0) return;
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
    final fillPaint = _fill;
    if (fillPaint != null) {
      canvas.drawPath(_path, fillPaint);
    }
    final strokePaint = _resolveStrokePaint();
    if (strokePaint != null) {
      final dash = _dashPattern;
      canvas.drawPath(
        dash == null || dash.isEmpty ? _path : _dashedPath(_path, dash),
        strokePaint,
      );
    }
    // saveLayer and save are both rolled back by saveCount.
    canvas.restoreToCount(saveCount);
  }

  /// Cuts the path into dashes by [pattern], advancing along the measured length of each contour segment.
  static Path _dashedPath(Path source, List<double> pattern) {
    final dashed = Path();
    var patternIndex = 0;
    var draw = true;
    for (final metric in source.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final step = pattern[patternIndex % pattern.length];
        if (!step.isFinite || step <= 0) {
          patternIndex++;
          continue;
        }
        final next =
            distance + step > metric.length ? metric.length : distance + step;
        if (draw) {
          dashed.addPath(metric.extractPath(distance, next), Offset.zero);
        }
        distance = next;
        patternIndex++;
        draw = !draw;
      }
    }
    return dashed;
  }

  /// The argument is in the **parent node's local coordinate system**: first restore it with the inverse of this element's [transform], then check in order
  /// visibility, clipping, and the bounding box, and finally judge in the zrender `Path#contain` order:
  /// stroke tolerance first, then fill.
  ///
  /// When [hitRect] is set, judge by that rectangle directly and skip the path outline; this lets a “visible
  /// triangle arrow” still have a 32×32 touch hot area.
  ///
  /// Judging only by `Path.contains` would make “a polyline with stroke only” almost untappable; here a distance tolerance based on
  /// stroke width is used, relaxed to [strokeContainThreshold] when there is no fill.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    final customHit = _hitRect;
    if (customHit != null) return customHit.contains(point);
    if (!boundingRect.contains(point)) return false;

    if (_hasStroke && _containStroke(point, _hitStrokeWidth)) return true;
    if (_hasFill) return _path.contains(point);
    return false;
  }

  /// Approximate distance test from a point to the path: sample the outline at `tolerance` steps; a hit if any sample point lands
  /// within tolerance. At most 2000 sample points per contour, so very long paths do not slow down hit testing.
  bool _containStroke(Offset point, double width) {
    final tolerance = width / 2;
    if (tolerance <= 0) return false;
    for (final metric in _path.computeMetrics()) {
      final length = metric.length;
      if (length <= 0) continue;
      final step = math.max(tolerance, length / 2000);
      for (var d = 0.0; d <= length; d += step) {
        final tangent = metric.getTangentForOffset(d);
        if (tangent == null) continue;
        if ((tangent.position - point).distance <= tolerance) return true;
      }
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

  /// **Fallback copy** of the stroke paint: callers commonly write `Paint()..color = red` and pass it
  /// directly to `stroke`, in which case the width is the default 0 and the style is the default [PaintingStyle.fill].
  /// Painting with it directly would produce a “fill” instead of a “stroke”, so both must be taken over by this element:
  /// the width comes from [_effectiveStrokeWidth] and the style is forced to [PaintingStyle.stroke].
  ///
  /// The copy is created **fresh on every call**, avoiding rewriting the caller’s [Paint];
  /// when the caller's style and width are already ready (`style == stroke` and the width matches), the
  /// original object is returned directly, with no extra allocation.
  ///
  /// No caching: the caller may rewrite the same [Paint] in place (changing color / shader),
  /// and a cache would keep the old value without noticing, causing later frames to paint wrong.
  Paint? _resolveStrokePaint() {
    final source = _stroke;
    if (source == null) return null;
    final width = _effectiveStrokeWidth;
    final needsCopy =
        source.style != PaintingStyle.stroke || width != source.strokeWidth;
    if (!needsCopy) return source;
    return Paint()
      ..blendMode = source.blendMode
      ..color = source.color
      ..colorFilter = source.colorFilter
      ..filterQuality = source.filterQuality
      ..isAntiAlias = source.isAntiAlias
      ..maskFilter = source.maskFilter
      ..shader = source.shader
      ..strokeCap = source.strokeCap
      ..strokeJoin = source.strokeJoin
      ..strokeMiterLimit = source.strokeMiterLimit
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
  }
}
