import 'dart:typed_data' show Float32List, Int32List;
import 'dart:ui' as ui show BlendMode, VertexMode, Vertices;
import 'dart:ui' show Canvas, Paint, Rect;

import 'grid_batch_element.dart';

/// Batch element for a single `Canvas.drawVertices` call: merges a whole batch of rectangles into 1 draw instruction.
///
/// Same regular-grid hit contract as [RectBatchElement] (see [GridBatchElement]);
/// the only difference is painting: each cell expands into 2 triangles (6 vertices), with colors given per vertex,
/// so 20,000 cells still produce only **one** `drawVertices` call, dropping both UI-thread recording and GPU submission
/// from “one draw call per cell” to 1.
///
/// The vertex arrays are built by the caller:
/// - [positions] has 12 floats per cell (6 vertices × x/y), with the triangle order
///   `(tl, tr, br)` + `(tl, br, bl)`；
/// - [vertexColors] has 6 ARGB values per cell, one color per vertex group (no gradient);
/// - [colors] is still **one** ARGB per cell, satisfying the [BatchElement.colors] invariant.
///
/// [boundingRect] is provided by the caller (cells may carry a 0.5px seam-covering expansion that the grid rectangle does not include).
class VerticesBatchElement extends GridBatchElement {
  VerticesBatchElement({
    super.id,
    required Float32List positions,
    required Int32List vertexColors,
    required super.colors,
    required super.columns,
    required super.rows,
    required super.origin,
    required super.cellWidth,
    required super.cellHeight,
    required super.seriesIndex,
    required super.cellToDataIndex,
    required Rect bounds,
    ui.Vertices? sharedVertices,
  })  : _positions = positions,
        _vertexColors = vertexColors,
        _sharedVertices = sharedVertices,
        _bounds = bounds,
        super(count: colors.length) {
    assert(
      positions.length == colors.length * 12,
      'positions must hold twelve floats per cell',
    );
    assert(
      vertexColors.length == colors.length * 6,
      'vertexColors must hold six colors per cell',
    );
  }

  final Float32List _positions;
  final Int32List _vertexColors;
  final Rect _bounds;

  /// Per-cell ARGB of the 6 vertices (one color per cell, same source as [colors]).
  ///
  /// Painting uses this array rather than [colors]; tests assert on it that the “actually rendered vertex colors”
  /// agree with the per-cell colors / visualMap mapping.
  Int32List get vertexColors => _vertexColors;

  /// The caller-cached native vertex object (reusable across builds when the geometry / color arrays are unchanged).
  ///
  /// Its lifecycle belongs to the caller: this element only borrows it and does not dispose it. When null, each [paintBatch]
  /// builds it on the spot and releases it promptly (the old behavior).
  final ui.Vertices? _sharedVertices;

  @override
  Rect get boundingRect => _bounds;

  /// The vertex arrays are the geometry itself, with no derived state to compute; an idempotent no-op.
  @override
  void update() {}

  /// One `drawVertices` paints the whole batch; [paint] only provides the blend mode (vertex colors carry their own colors).
  ///
  /// Vertices are a native resource: once recorded into a Picture, the Picture holds its own reference, so they can be
  /// released right after `drawVertices` returns instead of living across frames with the element. When the caller passes
  /// [VerticesBatchElement.sharedVertices], it is reused directly and not released (the geometry arrays are unchanged, and
  /// rebuilding every frame would pointlessly copy 1.5 MB into native memory).
  @override
  void paintBatch(Canvas canvas, Paint paint) {
    // An exactly tiled grid needs no AA: adjacent triangles share edges, and non-AA rasterization assigns pixels by the top-left
    // rule, so there are no seams and no double-blended dark lines along edges.
    paint.isAntiAlias = false;
    final shared = _sharedVertices;
    if (shared != null) {
      canvas.drawVertices(shared, ui.BlendMode.srcOver, paint);
      return;
    }
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      _positions,
      colors: _vertexColors,
    );
    try {
      canvas.drawVertices(vertices, ui.BlendMode.srcOver, paint);
    } finally {
      vertices.dispose();
    }
  }
}
