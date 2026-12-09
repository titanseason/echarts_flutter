/// Interaction id utilities: stable names for component elements and series data items.
///
/// Per the convention in SP4 technical design §3.1: after a hit, walk up the parent chain to the nearest legal id,
/// so hitting any child element inside a legend icon still resolves to `legend:{seriesIndex}`.
library;

import 'dart:ui' show Offset;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show Matrix4;

import '../render/element.dart';

/// Takes the first non-empty [Element.id] walking up the [Element.parent] chain.
///
/// Returns null when [element] is null or its whole parent chain has no id.
/// A hit on empty space (`element == null`) and “element carries no interaction id” are expressed uniformly this way.
String? nearestInteractionId(Element? element) {
  var node = element;
  while (node != null) {
    final id = node.id;
    if (id != null && id.isNotEmpty) return id;
    node = node.parent;
  }
  return null;
}

/// Position-aware interaction id resolution: walk up the parent chain from the hit element, use the inverse of the “scene root → node”
/// transform to restore [scenePoint] to the node’s local coordinates, then call
/// [Element.interactionIdAt].
///
/// This is the position-aware version of [nearestInteractionId] (see performance design §4.5):
/// - For ordinary elements, `interactionIdAt` directly returns the element's own [Element.id], behaving exactly like
///   [nearestInteractionId];
/// - Batch elements (e.g. `RectBatchElement`) can return
///   `series:{seriesIndex}:item:{dataIndex}` for the cell under the pointer, so different data items within the same element
///   can be distinguished;
/// - Empty-string ids are skipped just like in [nearestInteractionId], returning `null`
/// when the whole chain has no non-empty id.
///
/// [scenePoint] is in the same coordinate system as `ChartScene.hitTest`'s input (layer / scene-local
/// coordinates). Non-finite coordinates fall back to [nearestInteractionId] when they cannot be restored.
String? resolveInteractionId(Element? element, Offset scenePoint) {
  if (element == null) return null;
  if (!scenePoint.dx.isFinite || !scenePoint.dy.isFinite) {
    return nearestInteractionId(element);
  }

  // Collect the “hit element → root” chain; then multiply transforms downward from the root, precomputing each layer's local
  // coordinates. Hit semantics require taking the first non-empty id **from the deepest element upward**, so after coordinates are computed,
  // judge in chain order (deep → shallow).
  final chain = <Element>[];
  Element? node = element;
  while (node != null) {
    chain.add(node);
    node = node.parent;
  }
  final localPoints = List<Offset?>.filled(chain.length, null);

  var toScene = Matrix4.identity();
  for (var i = chain.length - 1; i >= 0; i--) {
    final current = chain[i];
    if (!current.transform.isIdentity()) {
      toScene = toScene.multiplied(current.transform);
    }
    final inverse = Matrix4.copy(toScene);
    // Degenerate transform: this layer and deeper ones cannot be restored; keep the coordinates already computed for ancestor layers.
    if (inverse.invert() == 0.0) break;
    localPoints[i] = MatrixUtils.transformPoint(inverse, scenePoint);
  }

  for (var i = 0; i < chain.length; i++) {
    final local = localPoints[i];
    if (local == null) continue;
    // Inverting a near-singular matrix may produce Infinity / NaN: such coordinates cannot express “which element was hit”,
    // so skip this layer (ancestor layers can still be judged), avoiding downstream floor() / grid back-computation errors.
    if (!local.dx.isFinite || !local.dy.isFinite) continue;
    final id = chain[i].interactionIdAt(local);
    if (id != null && id.isNotEmpty) return id;
  }
  return null;
}

/// The interaction id of a series data item: `series:{seriesIndex}:item:{dataIndex}`.
String seriesItemId(int seriesIndex, int dataIndex) =>
    'series:$seriesIndex:item:$dataIndex';

/// The interaction id of a whole series (line path / radar polygon, etc.): `series:{seriesIndex}`.
String seriesId(int seriesIndex) => 'series:$seriesIndex';

/// The strict form of a data-item id: `series:{non-negative integer}:item:{non-negative integer}`.
final RegExp _seriesItemPattern = RegExp(r'^series:(\d+):item:(\d+)$');

/// The strict form of a whole-series id: `series:{non-negative integer}`.
final RegExp _seriesPattern = RegExp(r'^series:(\d+)$');

/// Parses `series:{seriesIndex}:item:{dataIndex}`; other forms return `null`.
///
/// Only exact matches are accepted: `series:2`, `series:2:item:`, and `series:-1:item:0` are all illegal
/// ids (negative indices do not exist; prefix matching would let `series:2:item:1:extra` silently hit).
({int seriesIndex, int dataIndex})? parseSeriesItem(String? id) {
  if (id == null) return null;
  final match = _seriesItemPattern.firstMatch(id);
  if (match == null) return null;
  final seriesIndex = int.tryParse(match.group(1)!);
  final dataIndex = int.tryParse(match.group(2)!);
  if (seriesIndex == null || dataIndex == null) return null;
  return (seriesIndex: seriesIndex, dataIndex: dataIndex);
}

/// Parses a whole series' id `series:{seriesIndex}`; data-item ids and other forms return
/// `null` (use [parseSeriesItem] for data items; the two do not fall back to each other).
int? parseSeries(String? id) {
  if (id == null) return null;
  final match = _seriesPattern.firstMatch(id);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}
