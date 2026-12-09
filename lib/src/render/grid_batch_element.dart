import 'dart:typed_data' show Int32List;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import 'batch_element.dart';

/// Hit geometry for regular-grid batch elements: `origin` + inverse row/column lookup, O(1) and independent of element count.
///
/// Batch elements painted differently (per-rectangle / single `drawVertices`) share this hit contract,
/// so the row/column convention of `cellToDataIndex` has only one implementation.
///
/// All coordinates are in local coordinates; `transform` is applied only once, at the paint and hit entry points.
abstract class GridBatchElement extends BatchElement {
  GridBatchElement({
    super.id,
    required super.count,
    required super.colors,
    required super.seriesIndex,
    required this.columns,
    required this.rows,
    required this.origin,
    required this.cellWidth,
    required this.cellHeight,
    required Int32List cellToDataIndex,
  }) : _cellToDataIndex = cellToDataIndex;

  /// Number of grid columns.
  final int columns;

  /// Number of grid rows.
  final int rows;

  /// Top-left corner of the grid (in local coordinates).
  final Offset origin;

  /// Cell width (px); must be positive for hits to register.
  final double cellWidth;

  /// Cell height (px); must be positive for hits to register.
  final double cellHeight;

  /// Grid index (row-major) → original dataIndex; `-1` means an empty cell.
  final Int32List _cellToDataIndex;

  /// The rectangle spanned by the grid; per-rectangle subclasses may override it with a more precise union.
  @override
  Rect get boundingRect => Rect.fromLTWH(
        origin.dx,
        origin.dy,
        columns * cellWidth,
        rows * cellHeight,
      );

  /// The argument is in the **parent node's local coordinate system**: first restore it with
  /// the inverse of this element's [transform], then check visibility, clipping, bounding box, and grid hit in order.
  @override
  bool hitTest(Offset localPoint) {
    if (!visible || !hitTestEnabled) return false;
    final point = _toLocal(localPoint);
    if (point == null) return false;
    final clip = clipRect;
    if (clip != null && !clip.contains(point)) return false;
    if (!boundingRect.contains(point)) return false;
    return dataIndexAt(point) != null;
  }

  /// Compute the row/column by inverse grid lookup and consult [cellToDataIndex]; out of bounds or an empty cell returns `null`.
  ///
  /// Row/column inversion instead of comparing rectangles one by one, so hit cost is independent of cell count.
  @override
  int? dataIndexAt(Offset localPoint) {
    if (!localPoint.dx.isFinite || !localPoint.dy.isFinite) return null;
    if (cellWidth <= 0 || cellHeight <= 0) return null;
    final column = ((localPoint.dx - origin.dx) / cellWidth).floor();
    final row = ((localPoint.dy - origin.dy) / cellHeight).floor();
    if (column < 0 || column >= columns || row < 0 || row >= rows) {
      return null;
    }
    final cell = row * columns + column;
    if (cell >= _cellToDataIndex.length) return null;
    final dataIndex = _cellToDataIndex[cell];
    return dataIndex < 0 ? null : dataIndex;
  }

  /// Parent-local coordinates → this element’s local coordinates; returns null when the matrix is not invertible (degenerate transform).
  Offset? _toLocal(Offset point) {
    if (transform.isIdentity()) return point;
    final inverse = Matrix4.copy(transform);
    if (inverse.invert() == 0.0) return null;
    return MatrixUtils.transformPoint(inverse, point);
  }
}
