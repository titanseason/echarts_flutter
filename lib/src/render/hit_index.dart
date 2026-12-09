import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/rendering.dart' show Matrix4, MatrixUtils;

import 'element.dart';

/// Uniform-grid index of the elements in a layer, reducing hit queries from O(n) to O(candidate count).
///
/// Enabled only when the element count exceeds a threshold; built by a single traversal
/// of the layer tree, recording each **leaf**'s layer-space bounding box, clip region, and `layer → parent` transform.
class HitIndex {
  HitIndex({
    required Element root,
    required Size size,
    this.cellSize = 32,
  }) {
    _build(root, size);
  }

  final double cellSize;
  final Map<int, List<_IndexEntry>> _cells = <int, List<_IndexEntry>>{};
  int _cols = 0;
  int _rows = 0;

  /// Hit query; the argument uses the same layer coordinates as [Element.hitTest].
  Element? hitTest(Offset point) {
    if (_cols == 0 || _rows == 0) return null;
    final key = _keyFor(point);
    final candidates = _cells[key];
    if (candidates == null) return null;
    for (final entry in candidates) {
      final clip = entry.clip;
      if (clip != null && !clip.contains(point)) continue;
      final local = entry.layerToParent == null
          ? point
          : MatrixUtils.transformPoint(entry.layerToParent!, point);
      if (entry.element.hitTest(local)) return entry.element;
    }
    return null;
  }

  int _keyFor(Offset p) {
    final col = (p.dx / cellSize).floor().clamp(0, _cols - 1);
    final row = (p.dy / cellSize).floor().clamp(0, _rows - 1);
    return row * _cols + col;
  }

  void _build(Element root, Size size) {
    _cols = math.max(1, (size.width / cellSize).ceil());
    _rows = math.max(1, (size.height / cellSize).ceil());

    void visit(Element element, Matrix4 parentToLayer, Rect? clip) {
      // Pure-display subtrees (tooltip / axisPointer) are not indexed; hits fall through to the elements below.
      if (!element.hitTestEnabled) return;
      final toLayer = Matrix4.copy(parentToLayer)..multiply(element.transform);

      Rect? effectiveClip = clip;
      final clipRect = element.clipRect;
      if (clipRect != null) {
        final inLayer = MatrixUtils.transformRect(toLayer, clipRect);
        effectiveClip =
            effectiveClip == null ? inLayer : effectiveClip.intersect(inLayer);
        if (effectiveClip.isEmpty) return;
      }

      if (element.children.isEmpty) {
        if (!element.visible) return;
        // Use hitBounds instead of boundingRect: leaf elements may expand their tap area
        // (e.g. legend page arrows), so the index must cover the expanded region.
        final bounds = MatrixUtils.transformRect(toLayer, element.hitBounds);
        if (bounds.isEmpty) return;
        final layerToParent = parentToLayer.isIdentity()
            ? null
            : (Matrix4.copy(parentToLayer)..invert());
        final entry = _IndexEntry(element, layerToParent, effectiveClip);
        _addToCells(bounds, entry);
        return;
      }

      for (final child in element.children) {
        visit(child, toLayer, effectiveClip);
      }
    }

    visit(root, Matrix4.identity(), null);
  }

  void _addToCells(Rect bounds, _IndexEntry entry) {
    final minCol = (bounds.left / cellSize).floor().clamp(0, _cols - 1);
    final maxCol = (bounds.right / cellSize).floor().clamp(0, _cols - 1);
    final minRow = (bounds.top / cellSize).floor().clamp(0, _rows - 1);
    final maxRow = (bounds.bottom / cellSize).floor().clamp(0, _rows - 1);
    for (var row = minRow; row <= maxRow; row++) {
      for (var col = minCol; col <= maxCol; col++) {
        _cells.putIfAbsent(row * _cols + col, () => <_IndexEntry>[]).add(entry);
      }
    }
  }
}

class _IndexEntry {
  _IndexEntry(this.element, this.layerToParent, this.clip);

  final Element element;
  final Matrix4? layerToParent;
  final Rect? clip;
}
