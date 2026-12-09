import 'dart:typed_data' show Float32List, Int32List;
import 'dart:ui' show Canvas, Color, Paint, PaintingStyle, Rect;

import 'grid_batch_element.dart';

/// Batch rectangle element: merges many small rectangles on a regular grid into one node.
///
/// The typical consumer is heatmap: one paint per cell would mean thousands of
/// `drawRect` calls and paint allocations, so this uses a compact loop sharing one [Paint].
///
/// Geometry is expressed with flat arrays: [rects] describes one `x, y, width, height` per 4 doubles,
/// one-to-one with [colors]; hit testing does not compare rectangles one by one but inverts the row/column from [origin] /
/// [cellWidth] / [cellHeight] and looks up `cellToDataIndex`, O(1).
///
/// All coordinates are in local coordinates; [transform] is applied only once, at the paint and hit entry points.
///
/// [boundingRect] is computed once at construction; rewriting [rects] or the stroke arrays in place makes the bounding box stale,
/// so geometry changes should rebuild the element. Rewriting `colors` / `strokeColors` in place only affects colors,
/// and can be used to recolor, but **the caller must trigger a repaint** (`update()` is an idempotent no-op, so the scene
/// will not notice that the array contents changed on its own).
class RectBatchElement extends GridBatchElement {
  RectBatchElement({
    super.id,
    required Float32List rects,
    required super.colors,
    required super.columns,
    required super.rows,
    required super.origin,
    required super.cellWidth,
    required super.cellHeight,
    required super.seriesIndex,
    required super.cellToDataIndex,
    Int32List? strokeColors,
    Float32List? strokeWidths,
  })  : _rects = rects,
        _strokeColors = strokeColors,
        _strokeWidths = strokeWidths,
        super(count: colors.length) {
    assert(
      rects.length == colors.length * 4,
      'rects must hold four doubles per color',
    );
    assert(
      strokeColors == null || strokeColors.length == colors.length,
      'strokeColors must match colors length',
    );
    assert(
      strokeWidths == null || strokeWidths.length == colors.length,
      'strokeWidths must match colors length',
    );
    _bounds = _computeBounds();
  }

  final Float32List _rects;

  /// Per-cell stroke color; `null` means no stroke.
  final Int32List? _strokeColors;

  /// Per-cell stroke width (px); `null` or a value `<= 0` means that cell has no stroke.
  final Float32List? _strokeWidths;

  late final Rect _bounds;

  /// The union computed at construction, expanded outward by half the maximum [strokeWidths],
  /// so the bounding box covers every pixel the stroke paints (same convention as `PathElement`).
  @override
  Rect get boundingRect => _bounds;

  Rect _computeBounds() {
    if (count == 0) return Rect.zero;
    var left = double.infinity;
    var top = double.infinity;
    var right = double.negativeInfinity;
    var bottom = double.negativeInfinity;
    for (var i = 0; i < count; i++) {
      final base = i * 4;
      final x = _rects[base];
      final y = _rects[base + 1];
      final rightEdge = x + _rects[base + 2];
      final bottomEdge = y + _rects[base + 3];
      if (x < left) left = x;
      if (y < top) top = y;
      if (rightEdge > right) right = rightEdge;
      if (bottomEdge > bottom) bottom = bottomEdge;
    }
    var bounds = Rect.fromLTRB(left, top, right, bottom);
    final strokeWidth = _maxStrokeWidth;
    if (strokeWidth > 0) bounds = bounds.inflate(strokeWidth / 2);
    return bounds;
  }

  double get _maxStrokeWidth {
    final widths = _strokeWidths;
    if (widths == null) return 0;
    var maxWidth = 0.0;
    for (final width in widths) {
      if (width > maxWidth) maxWidth = width;
    }
    return maxWidth;
  }

  /// The flat arrays are the geometry itself, with no derived state to compute; an idempotent no-op.
  @override
  void update() {}

  /// Fill first; then draw the border again in the stroke color when that cell’s [strokeWidths] is greater than 0.
  ///
  /// [paint] is shared by the base class, so `style` and `strokeWidth` must be reset explicitly here,
  /// or the previous cell's stroke state will pollute the next cell's fill.
  @override
  void paintPrimitive(Canvas canvas, int index, Paint paint) {
    final base = index * 4;
    final rect = Rect.fromLTWH(
      _rects[base],
      _rects[base + 1],
      _rects[base + 2],
      _rects[base + 3],
    );
    paint.style = PaintingStyle.fill;
    canvas.drawRect(rect, paint);

    final width = _strokeWidths?[index] ?? 0.0;
    if (width <= 0) return;
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = Color(_strokeColors?[index] ?? colors[index]);
    canvas.drawRect(rect, paint);
  }
}
