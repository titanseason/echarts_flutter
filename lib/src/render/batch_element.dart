import 'dart:typed_data' show Int32List;
import 'dart:ui' show Canvas, Color, Offset, Paint;

import 'package:flutter/foundation.dart' show protected;

import '../interaction/interaction_id.dart' show seriesItemId;
import 'element.dart';

/// Batch element base class: merges many homogeneous small elements into one node.
///
/// Subclasses only provide two capabilities:
/// - [paintBatch]: paints the whole batch onto the canvas; the default implementation
///   calls [paintPrimitive] per item, while subclasses that paint in one pass (e.g. `drawVertices`) can override it wholesale;
/// - [dataIndexAt]: determines which element the local coordinate hits.
///
/// The paint loop, opacity, clipping, and interaction-id resolution are handled uniformly
/// by the base class so subclasses do not reimplement them, avoiding two different conventions for the hit path and the paint path.
abstract class BatchElement extends Element {
  BatchElement({
    super.id,
    required this.count,
    required this.colors,
    required this.seriesIndex,
  });

  /// Element count.
  final int count;

  /// Per-element ARGB colors (alpha already multiplied in), of length [count].
  ///
  /// Subclasses that paint once with per-vertex colors should also keep this invariant
  /// (hit testing and debugging take colors per element), using their own vertex color array when painting.
  final Int32List colors;

  /// The owning series index, used to build the return value of [interactionIdAt].
  final int seriesIndex;

  /// The original dataIndex of the element hit by [localPoint] in local coordinates;
  /// returns `null` when nothing is hit (blank / clipped / empty cell).
  int? dataIndexAt(Offset localPoint);

  /// Paints the [index]-th element, reusing the [paint] passed in by the caller.
  ///
  /// Implementations must set the varying properties themselves (`style` / `color` / `strokeWidth`, etc.);
  /// they cannot assume [paint] still holds the previous round’s state.
  ///
  /// Subclasses that only override [paintBatch] do not need to implement it.
  void paintPrimitive(Canvas canvas, int index, Paint paint) {
    throw UnimplementedError(
      '$runtimeType must override paintPrimitive or paintBatch',
    );
  }

  /// Paints the whole batch. Draws item by item by default; subclasses that can paint everything in one pass override it wholesale.
  @protected
  void paintBatch(Canvas canvas, Paint paint) {
    for (var i = 0; i < count; i++) {
      paint.color = Color(colors[i]);
      paintPrimitive(canvas, i, paint);
    }
  }

  /// Same convention as `PathElement.paint`: visibility → `save` → `transform` → `clipRect`
  /// → `saveLayer` when `opacity < 1` → batch paint → a single rollback.
  @override
  void paint(Canvas canvas) {
    if (!visible || opacity <= 0 || count <= 0) return;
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
    paintBatch(canvas, Paint());
    // saveLayer and save are both rolled back by saveCount.
    canvas.restoreToCount(saveCount);
  }

  /// Interaction id of the hit element: `series:{seriesIndex}:item:{dataIndex}`.
  ///
  /// [localPoint] is in local coordinates, consistent with [dataIndexAt].
  @override
  String? interactionIdAt(Offset localPoint) {
    final dataIndex = dataIndexAt(localPoint);
    return dataIndex == null ? null : seriesItemId(seriesIndex, dataIndex);
  }
}
